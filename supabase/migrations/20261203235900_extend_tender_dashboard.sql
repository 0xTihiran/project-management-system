create or replace function public.get_portfolio_dashboard()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;
    v_result jsonb;

begin

    v_user_id := private.require_active_user();

    with portfolio as materialized (

        select *
        from private.get_accessible_portfolio_projects()

    ),

    summary as (

        select jsonb_build_object(

            'total_projects', count(*),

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
            ),

            'due_today', count(*) filter (
                where schedule_health = 'due_today'
            ),

            'due_soon', count(*) filter (
                where schedule_health = 'due_soon'
            ),

            'on_track', count(*) filter (
                where schedule_health = 'on_track'
            ),

            'overall_progress',

                coalesce(
                    round(
                        avg(progress) filter (
                            where status <> 'cancelled'
                        ),
                        2
                    ),
                    0
                )

        ) as data

        from portfolio

    ),

    status_distribution as (

        select jsonb_agg(

            jsonb_build_object(
                'status', s.value,
                'count', (
                    select count(*)
                    from portfolio p
                    where p.status = s.value
                )
            )

            order by s.ordinality

        ) as data

        from unnest(
            enum_range(null::public.project_status)
        ) with ordinality as s(value, ordinality)

    ),

    priority_distribution as (

        select jsonb_agg(

            jsonb_build_object(
                'priority', s.value,
                'count', (
                    select count(*)
                    from portfolio p
                    where p.priority = s.value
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
                    from portfolio p
                    where p.schedule_health = s.value
                )
            )

            order by s.ordinality

        ) as data

        from unnest(
            enum_range(null::public.schedule_health)
        ) with ordinality as s(value, ordinality)

    ),

    upcoming_deadlines as (

        select coalesce(

            jsonb_agg(
                to_jsonb(d)
                order by
                    d.planned_completion_date,
                    d.project_id
            ),

            '[]'::jsonb

        ) as data

        from (

            select
                project_id,
                project_code,
                project_name,
                priority,
                status,
                planned_completion_date,
                progress,
                schedule_health,
                days_remaining

            from portfolio

            where status not in (
                'completed',
                'cancelled'
            )

              and days_remaining >= 0

            order by
                planned_completion_date,
                project_id

            limit 10

        ) d

    ),

    overdue_projects as (

        select coalesce(

            jsonb_agg(
                to_jsonb(d)
                order by
                    d.planned_completion_date,
                    d.project_id
            ),

            '[]'::jsonb

        ) as data

        from (

            select
                project_id,
                project_code,
                project_name,
                priority,
                status,
                planned_completion_date,
                progress,
                schedule_health,
                days_remaining

            from portfolio

            where schedule_health = 'overdue'

            order by
                planned_completion_date,
                project_id

            limit 10

        ) d

    ),

    recent_projects as (

        select coalesce(

            jsonb_agg(
                to_jsonb(r)
                order by
                    r.updated_at desc,
                    r.project_id
            ),

            '[]'::jsonb

        ) as data

        from (

            select *
            from portfolio

            order by
                updated_at desc,
                project_id

            limit 10

        ) r

    )

    select jsonb_build_object(

        'user_id', v_user_id,

        'role', private.current_user_role(),

        'as_of_date', private.application_today(),

        'summary', summary.data,
        'projects', coalesce((select jsonb_agg(
            jsonb_build_object('project_id', p.project_id, 'project_code', p.project_code,
              'project_name', p.project_name, 'status', p.status, 'priority', p.priority,
              'progress', p.progress, 'schedule_health', p.schedule_health,
              'days_remaining', p.days_remaining, 'planned_completion_date', p.planned_completion_date,
              'actual_completion_date', p.actual_completion_date,
              'stages', coalesce((select jsonb_agg(jsonb_build_object(
                'id', a.id, 'name', a.name, 'status', a.status,
                'planned_completion_date', a.planned_completion_date,
                'actual_completion_date', a.actual_completion_date,
                'schedule_health', private.get_activity_schedule_health(p.project_id, a.id)
              ) order by h.sort_path, a.id)
              from private.get_project_dashboard_activities(p.project_id) h
              join public.activities a on a.id = h.activity_id and a.project_id = p.project_id
              where a.parent_id is null and not a.is_deleted), '[]'::jsonb))
            order by p.updated_at desc, p.project_id) from portfolio p), '[]'::jsonb),

        'status_distribution',
            status_distribution.data,

        'priority_distribution',
            priority_distribution.data,

        'schedule_health_distribution',
            health_distribution.data,

        'upcoming_deadlines',
            upcoming_deadlines.data,

        'overdue_projects',
            overdue_projects.data,

        'recent_projects',
            recent_projects.data

    )

    into v_result

    from summary
    cross join status_distribution
    cross join priority_distribution
    cross join health_distribution
    cross join upcoming_deadlines
    cross join overdue_projects
    cross join recent_projects;

    return v_result;

end;
$function$;

revoke all on function public.get_portfolio_dashboard() from public, anon;
grant execute on function public.get_portfolio_dashboard() to authenticated;
