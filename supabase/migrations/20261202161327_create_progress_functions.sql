
create function private.get_eligible_activities(
    p_project_id uuid
)
returns setof public.activities
language sql
stable
security definer
set search_path = ''
as $$
    with recursive activity_tree as (

        select a.*
        from public.activities a
        join public.projects p
            on p.id = a.project_id
        where a.project_id = p_project_id
          and a.parent_id is null
          and a.is_deleted = false
          and a.status <> 'cancelled'
          and p.is_deleted = false

        union all

        select child.*
        from public.activities child
        join activity_tree parent
            on child.parent_id = parent.id
           and child.project_id = parent.project_id
        where child.is_deleted = false
          and child.status <> 'cancelled'

    )
    select *
    from activity_tree;
$$;


create function private.get_project_leaf_activities(
    p_project_id uuid
)
returns setof public.activities
language sql
stable
security definer
set search_path = ''
as $$
    with eligible as materialized (
        select *
        from private.get_eligible_activities(
            p_project_id
        )
    )
    select a.*
    from eligible a
    where not exists (
        select 1
        from eligible child
        where child.parent_id = a.id
    );
$$;


create function private.calculate_activity_progress(
    p_project_id uuid,
    p_activity_id uuid
)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
    with recursive eligible as materialized (

        select *
        from private.get_eligible_activities(
            p_project_id
        )

    ),

    descendants as (

        select
            a.id,
            a.parent_id,
            a.status,
            a.progress
        from eligible a
        where a.id = p_activity_id

        union all

        select
            child.id,
            child.parent_id,
            child.status,
            child.progress
        from eligible child
        join descendants parent
            on child.parent_id = parent.id

    ),

    leaf_activities as (

        select d.*
        from descendants d
        where not exists (
            select 1
            from descendants child
            where child.parent_id = d.id
        )

    )

    select coalesce(
        round(
            avg(
                case
                    when status = 'completed'
                        then 100::numeric
                    else progress::numeric
                end
            ),
            2
        ),
        0::numeric
    )
    from leaf_activities;
$$;


create function private.calculate_project_progress(
    p_project_id uuid
)
returns numeric
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_status public.project_status;
    v_progress numeric;
begin
    select p.status
    into v_status
    from public.projects p
    where p.id = p_project_id
      and p.is_deleted = false;

    if not found then
        return 0;
    end if;

    if v_status = 'completed' then
        return 100;
    end if;

    if v_status = 'cancelled' then
        return 0;
    end if;

    select coalesce(
        round(
            avg(
                case
                    when a.status = 'completed'
                        then 100::numeric
                    else a.progress::numeric
                end
            ),
            2
        ),
        0::numeric
    )
    into v_progress
    from private.get_project_leaf_activities(
        p_project_id
    ) a;

    return v_progress;
end;
$$;


create function private.calculate_portfolio_progress()
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
    select coalesce(
        round(
            avg(
                private.calculate_project_progress(
                    p.id
                )
            ),
            2
        ),
        0::numeric
    )
    from public.projects p
    where p.is_deleted = false
      and p.status <> 'cancelled'
      and private.can_access_project(p.id);
$$;


create function public.get_project_progress(
    p_project_id uuid
)
returns numeric
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
    perform private.require_active_user();

    if not private.can_access_project(
        p_project_id
    ) then
        raise exception
            'Project access denied'
            using errcode = '42501';
    end if;

    return private.calculate_project_progress(
        p_project_id
    );
end;
$$;

create function public.get_activity_progress(
    p_project_id uuid,
    p_activity_id uuid
)
returns numeric
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
    perform private.require_active_user();

    if not private.can_access_project(
        p_project_id
    ) then
        raise exception
            'Project access denied'
            using errcode = '42501';
    end if;

    perform private.require_active_activity(
        p_project_id,
        p_activity_id
    );

    return private.calculate_activity_progress(
        p_project_id,
        p_activity_id
    );
end;
$$;

revoke all on function
    public.get_project_progress(uuid)
    from public, anon, authenticated;

revoke all on function
    public.get_activity_progress(uuid, uuid)
    from public, anon, authenticated;

revoke all on all functions in schema private
    from public, anon, authenticated;

