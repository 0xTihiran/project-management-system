
create function private.validate_activity_dependency()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
    v_cycle_exists boolean;
    v_active_count integer;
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
                'Dependency identity and project cannot change'
                using errcode = '23514';
        end if;

    end if;

    if not new.is_active then
        return new;
    end if;

    if new.predecessor_id = new.successor_id then
        raise exception
            'An activity cannot depend on itself'
            using errcode = '23514';
    end if;

    if not exists (
        select 1
        from public.projects p
        where p.id = new.project_id
          and p.is_deleted = false
    ) then
        raise exception
            'Dependency requires an active project'
            using errcode = '23514';
    end if;

    select count(*)
    into v_active_count
    from public.activities a
    where a.project_id = new.project_id
      and a.id in (
          new.predecessor_id,
          new.successor_id
      )
      and a.is_deleted = false;

    if v_active_count <> 2 then
        raise exception
            'Dependencies require two active activities in the same project'
            using errcode = '23514';
    end if;

    with recursive reachable as (
        select new.successor_id as activity_id

        union

        select d.successor_id
        from public.activity_dependencies d
        join reachable r
            on d.predecessor_id = r.activity_id
        where d.project_id = new.project_id
          and d.is_active = true
          and d.id <> new.id
    )
    select exists (
        select 1
        from reachable
        where activity_id = new.predecessor_id
    )
    into v_cycle_exists;

    if v_cycle_exists then
        raise exception
            'Circular activity dependency is not allowed'
            using errcode = '23514';
    end if;

    return new;
end;
$$;

create trigger trg_20_validate_dependency
before insert or update
on public.activity_dependencies
for each row
execute function
    private.validate_activity_dependency();

revoke all on all functions in schema private
    from public, anon, authenticated;
