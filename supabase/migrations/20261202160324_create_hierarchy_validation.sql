
-- Serialize hierarchy changes within each project.

create function private.lock_project_structure(
    p_project_id uuid
)
returns void
language plpgsql
set search_path = ''
as $$
begin
    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(
            p_project_id::text,
            0
        )
    );
end;
$$;

create function private.validate_activity_hierarchy()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
    v_parent_deleted boolean;
    v_cycle_exists boolean;
begin
    perform private.lock_project_structure(
        new.project_id
    );

    if tg_op = 'UPDATE' then

        if new.id is distinct from old.id
           or new.project_id
              is distinct from old.project_id
        then
            raise exception
                'Activity identity and project cannot change'
                using errcode = '23514';
        end if;

    end if;

    -- Soft deletion is handled separately.

    if new.is_deleted then
        return new;
    end if;

    if not exists (
        select 1
        from public.projects p
        where p.id = new.project_id
          and p.is_deleted = false
    ) then
        raise exception
            'Activity requires an active project'
            using errcode = '23514';
    end if;

    if new.parent_id is null then
        return new;
    end if;

    if new.parent_id = new.id then
        raise exception
            'An activity cannot be its own parent'
            using errcode = '23514';
    end if;

    select a.is_deleted
    into v_parent_deleted
    from public.activities a
    where a.id = new.parent_id
      and a.project_id = new.project_id;

    if not found then
        raise exception
            'Parent activity must belong to the same project'
            using errcode = '23514';
    end if;

    if v_parent_deleted then
        raise exception
            'Cannot assign an activity to a deleted parent'
            using errcode = '23514';
    end if;

    with recursive ancestors as (
        select
            a.id,
            a.parent_id
        from public.activities a
        where a.id = new.parent_id
          and a.project_id = new.project_id

        union

        select
            p.id,
            p.parent_id
        from public.activities p
        join ancestors an
            on p.id = an.parent_id
        where p.project_id = new.project_id
    )
    select exists (
        select 1
        from ancestors
        where id = new.id
    )
    into v_cycle_exists;

    if v_cycle_exists then
        raise exception
            'Circular activity hierarchy is not allowed'
            using errcode = '23514';
    end if;

    return new;
end;
$$;

create trigger trg_20_validate_activity_hierarchy
before insert or update
on public.activities
for each row
execute function
    private.validate_activity_hierarchy();

-- Return the activity hierarchy as a readable path.

create function private.get_activity_hierarchy_path(
    p_activity_id uuid
)
returns text
language sql
stable
set search_path = ''
as $$
    with recursive hierarchy as (
        select
            a.id,
            a.parent_id,
            a.name,
            a.project_id,
            0 as depth,
            array[a.id] as visited
        from public.activities a
        where a.id = p_activity_id

        union all

        select
            p.id,
            p.parent_id,
            p.name,
            p.project_id,
            h.depth + 1,
            h.visited || p.id
        from public.activities p
        join hierarchy h
            on p.id = h.parent_id
           and p.project_id = h.project_id
        where not p.id = any(h.visited)
    )
    select string_agg(
        name,
        ' / ' order by depth desc
    )
    from hierarchy;
$$;

revoke all on all functions in schema private
    from public, anon, authenticated;
