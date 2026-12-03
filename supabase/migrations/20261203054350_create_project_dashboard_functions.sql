
-- ============================================================
-- Project dashboard metrics
-- Recursive activity progress and planned/actual schedule data.
-- ============================================================


-- 1. Project activity dashboard data.

create function private.get_project_dashboard_activities(
    p_project_id uuid
)
returns table (
    activity_id uuid,
    parent_id uuid,
    activity_name text,
    hierarchy_path text,
    depth integer,
    sort_order integer,
    sort_path integer[],
    priority public.priority_level,
    status public.activity_status,
    stored_progress numeric,
    progress numeric,
    planned_completion_date date,
    actual_completion_date date,
    schedule_health public.schedule_health,
    days_remaining integer,
    child_count bigint,
    is_leaf boolean,
    is_eligible boolean,
    updated_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$

    with recursive activity_tree as (

        select
            a.id,
            a.parent_id,
            a.name,
            a.name::text as hierarchy_path,
            0::integer as depth,
            array[a.sort_order]::integer[] as sort_path

        from public.activities a

        where a.project_id = p_project_id
          and a.parent_id is null
          and a.is_deleted = false

        union all

        select
            a.id,
            a.parent_id,
            a.name,
            (
                t.hierarchy_path || ' / ' || a.name
            )::text,
            t.depth + 1,
            t.sort_path || a.sort_order

        from public.activities a

        join activity_tree t
            on a.parent_id = t.id

        where a.project_id = p_project_id
          and a.is_deleted = false

    ),

    eligible_tree as materialized (

        select e.id

        from private.get_eligible_activities(
            p_project_id
        ) e

    ),

    child_counts as (

        select
            a.parent_id,
            count(*) as total

        from public.activities a

        where a.project_id = p_project_id
          and a.is_deleted = false
          and a.parent_id is not null

        group by a.parent_id

    )

    select

        a.id,
        a.parent_id,
        a.name,
        t.hierarchy_path,
        t.depth,
        a.sort_order,
        t.sort_path,
        a.priority,
        a.status,
        a.progress,

        private.calculate_activity_progress(
            p_project_id,
            a.id
        ),

        a.planned_completion_date,
        a.actual_completion_date,

        private.get_activity_schedule_health(
            p_project_id,
            a.id
        ),

        private.calculate_days_remaining(
            a.planned_completion_date
        ),

        coalesce(c.total, 0),

        coalesce(c.total, 0) = 0,

        exists (
            select 1
            from eligible_tree e
            where e.id = a.id
        ),

        a.updated_at

    from activity_tree t

    join public.activities a
        on a.id = t.id

    left join child_counts c
        on c.parent_id = a.id

    order by
        t.sort_path,
        a.id;

$function$;


-- 2. Project dashboard RPC.

create function public.get_project_dashboard(
    p_project_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;
    v_project public.projects;
    v_can_manage boolean;
    v_result jsonb;

begin

    -- Authenticate and authorize.

    v_user_id :=
        private.require_active_user();

    if not private.can_access_project(p_project_id)
    then

        raise exception
            using
                errcode = '42501',
                message = 'Project access denied';

    end if;

    v_project :=
        private.require_active_project(
            p_project_id
        );

    v_can_manage :=
        private.can_manage_project(
            p_project_id
        );


    with activities as materialized (

        select *
        from private.get_project_dashboard_activities(
            p_project_id
        )

    ),

    activity_summary as (

        select jsonb_build_object(

            'total_activities', count(*),

            'total_stages', count(*) filter (
                where parent_id is null
            ),

            'total_subparts', count(*) filter (
                where parent_id is not null
            ),

            'leaf_activities', count(*) filter (
                where is_leaf
            ),

            'eligible_activities', count(*) filter (
                where is_eligible
            ),

            'not_started', count(*) filter (
                where status = 'not_started'
            ),

            'in_progress', count(*) filter (
                where status = 'in_progress'
            ),

            'under_review', count(*) filter (
                where status = 'under_review'
            ),

            'on_hold', count(*) filter (
                where status = 'on_hold'
            ),

            'blocked', count(*) filter (
                where status = 'blocked'
            ),

            'completed', count(*) filter (
                where status = 'completed'
            ),

            'cancelled', count(*) filter (
                where status = 'cancelled'
            ),

            'overdue', count(*) filter (
                where schedule_health = 'overdue'
                  and is_eligible
            ),

            'due_today', count(*) filter (
                where schedule_health = 'due_today'
                  and is_eligible
            ),

            'due_soon', count(*) filter (
                where schedule_health = 'due_soon'
                  and is_eligible
            )

        ) as data

        from activities

    ),

    status_distribution as (

        select jsonb_agg(

            jsonb_build_object(

                'status', s.value,

                'count', (
                    select count(*)
                    from activities a
                    where a.status = s.value
                )

            )

            order by s.ordinality

        ) as data

        from unnest(
            enum_range(null::public.activity_status)
        ) with ordinality as s(value, ordinality)

    ),

    priority_distribution as (

        select jsonb_agg(

            jsonb_build_object(

                'priority', s.value,

                'count', (
                    select count(*)
                    from activities a
                    where a.priority = s.value
                )

            )

            order by s.ordinality

        ) as data

        from unnest(
            enum_range(null::public.priority_level)
        ) with ordinality as s(value, ordinality)

    ),

    health_distribution as (

        select jsonb_agg(

            jsonb_build_object(

                'schedule_health', s.value,

                'count', (
                    select count(*)
                    from activities a
                    where a.schedule_health = s.value
                )

            )

            order by s.ordinality

        ) as data

        from unnest(
            enum_range(null::public.schedule_health)
        ) with ordinality as s(value, ordinality)

    ),

    stage_progress as (

        select coalesce(

            jsonb_agg(

                to_jsonb(s)

                order by
                    s.sort_order,
                    s.activity_id

            ),

            '[]'::jsonb

        ) as data

        from (

            select

                activity_id,
                activity_name,
                sort_order,
                priority,
                status,
                progress,
                planned_completion_date,
                actual_completion_date,
                schedule_health,
                days_remaining,
                child_count,
                is_eligible

            from activities

            where parent_id is null

        ) s

    ),

    stage_schedule as (

        select coalesce(

            jsonb_agg(

                jsonb_build_object(

                    'activity_id',
                        a.activity_id,

                    'stage_name',
                        a.activity_name,

                    'sort_order',
                        a.sort_order,

                    'status',
                        a.status,

                    'planned_completion_date',
                        a.planned_completion_date,

                    'actual_completion_date',
                        a.actual_completion_date

                )

                order by
                    a.sort_order,
                    a.activity_id

            ),

            '[]'::jsonb

        ) as data

        from activities a

        where a.parent_id is null
          and a.is_eligible

    ),

    activity_hierarchy as (

        select coalesce(

            jsonb_agg(

                to_jsonb(a)

                order by
                    a.sort_path,
                    a.activity_id

            ),

            '[]'::jsonb

        ) as data

        from activities a

    ),

    overdue_activities as (

        select coalesce(

            jsonb_agg(

                to_jsonb(a)

                order by
                    a.planned_completion_date,
                    a.activity_id

            ),

            '[]'::jsonb

        ) as data

        from (

            select
                activity_id,
                parent_id,
                activity_name,
                hierarchy_path,
                priority,
                status,
                progress,
                planned_completion_date,
                days_remaining,
                schedule_health

            from activities

            where schedule_health = 'overdue'
              and is_eligible

            order by
                planned_completion_date,
                activity_id

            limit 10

        ) a

    ),

    upcoming_activities as (

        select coalesce(

            jsonb_agg(

                to_jsonb(a)

                order by
                    a.planned_completion_date,
                    a.activity_id

            ),

            '[]'::jsonb

        ) as data

        from (

            select
                activity_id,
                parent_id,
                activity_name,
                hierarchy_path,
                priority,
                status,
                progress,
                planned_completion_date,
                days_remaining,
                schedule_health

            from activities

            where status not in (
                'completed',
                'cancelled'
            )

              and is_eligible
              and days_remaining >= 0

            order by
                planned_completion_date,
                activity_id

            limit 10

        ) a

    )

    select jsonb_build_object(

        'project_id',
            p_project_id,

        'user_id',
            v_user_id,

        'role',
            private.current_user_role(),

        'can_manage_project',
            v_can_manage,

        'as_of_date',
            private.application_today(),

        'project',
            to_jsonb(v_project),

        'summary',

            jsonb_build_object(

                'overall_progress',

                    private.calculate_project_progress(
                        p_project_id
                    ),

                'schedule_health',

                    private.get_project_schedule_health(
                        p_project_id
                    ),

                'days_remaining',

                    private.calculate_days_remaining(
                        v_project.planned_completion_date
                    )

            ) || activity_summary.data,

        'status_distribution',
            status_distribution.data,

        'priority_distribution',
            priority_distribution.data,

        'schedule_health_distribution',
            health_distribution.data,

        'stage_progress',
            stage_progress.data,

        'stage_schedule',
            stage_schedule.data,

        'activity_hierarchy',
            activity_hierarchy.data,

        'overdue_activities',
            overdue_activities.data,

        'upcoming_activities',
            upcoming_activities.data

    )

    into v_result

    from activity_summary
    cross join status_distribution
    cross join priority_distribution
    cross join health_distribution
    cross join stage_progress
    cross join stage_schedule
    cross join activity_hierarchy
    cross join overdue_activities
    cross join upcoming_activities;

    return v_result;

end;
$function$;


-- 3. Restrict access until Phase 04G.

revoke all on function
    private.get_project_dashboard_activities(uuid)
from public, anon, authenticated;

revoke all on function
    public.get_project_dashboard(uuid)
from public, anon, authenticated;
