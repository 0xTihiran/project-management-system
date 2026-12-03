
-- ============================================================
-- Completed project schedule variance calculations
-- Original locked baselines are the source of planned dates.
-- ============================================================


-- 1. Calculate signed calendar-day variance.

create function private.calculate_schedule_variance(
    p_planned_date date,
    p_actual_date date
)
returns integer
language sql
immutable
strict
set search_path = ''
as $function$

    select p_actual_date - p_planned_date;

$function$;


-- 2. Classify schedule variance.

create function private.classify_schedule_variance(
    p_variance integer
)
returns text
language sql
immutable
set search_path = ''
as $function$

    select case

        when p_variance is null
            then 'not_applicable'

        when p_variance < 0
            then 'early'

        when p_variance = 0
            then 'on_time'

        else 'delayed'

    end;

$function$;


-- 3. Retrieve the original locked planned baseline.
--
-- Never substitute the current project or activity date
-- if a baseline record is missing.

create function private.get_report_planned_baseline(
    p_project_id uuid,
    p_activity_id uuid,
    p_date_type text
)
returns date
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_planned_date date;

begin

    if p_date_type is null

       or p_date_type not in (
           'planned_start',
           'planned_completion'
       )

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid planned baseline date type';

    end if;


    if p_activity_id is not null

       and p_date_type <> 'planned_completion'

    then

        raise exception
            using
                errcode = '22023',
                message =
                    'Activities only support planned completion baselines';

    end if;


    select b.planned_date

    into v_planned_date

    from public.planned_baselines b

    where b.project_id = p_project_id

      and b.activity_id
          is not distinct from p_activity_id

      and b.date_type::text = p_date_type;


    if not found or v_planned_date is null then

        raise exception
            using
                errcode = '23514',
                message = 'Required planned baseline is missing',

                detail = format(
                    'Project: %s, Activity: %s, Date type: %s',
                    p_project_id,
                    p_activity_id,
                    p_date_type
                );

    end if;


    return v_planned_date;

end;
$function$;


-- 4. Project-level schedule variance.

create function private.get_project_schedule_variance(
    p_project_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_project public.projects;

    v_planned_start date;
    v_planned_completion date;

    v_start_variance integer;
    v_completion_variance integer;

    v_planned_duration integer;
    v_actual_duration integer;
    v_duration_variance integer;

begin

    v_project :=
        private.require_active_project(p_project_id);


    -- Variance is available only after formal completion.

    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Schedule variance is available only for completed projects';

    end if;


    perform private.validate_completed_project_integrity(
        p_project_id
    );


    -- Retrieve original planned baselines.

    v_planned_start :=
        private.get_report_planned_baseline(

            p_project_id,

            null::uuid,

            'planned_start'

        );


    v_planned_completion :=
        private.get_report_planned_baseline(

            p_project_id,

            null::uuid,

            'planned_completion'

        );


    -- Detect inconsistent baseline records.

    if v_planned_start
        is distinct from v_project.planned_start_date

    or v_planned_completion
        is distinct from v_project.planned_completion_date

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Project planned dates do not match locked baselines';

    end if;


    v_start_variance :=
        private.calculate_schedule_variance(

            v_planned_start,

            v_project.actual_start_date

        );


    v_completion_variance :=
        private.calculate_schedule_variance(

            v_planned_completion,

            v_project.actual_completion_date

        );


    -- Durations use elapsed calendar days.
    -- Same-day start and completion equals zero days.

    v_planned_duration :=
        v_planned_completion - v_planned_start;


    v_actual_duration :=
        v_project.actual_completion_date
        - v_project.actual_start_date;


    v_duration_variance :=
        v_actual_duration - v_planned_duration;


    return jsonb_build_object(

        'project_id', p_project_id,

        'project_code', v_project.project_code,

        'project_name', v_project.name,

        'status', v_project.status,

        'planned_start_date', v_planned_start,

        'actual_start_date',
            v_project.actual_start_date,

        'start_variance_days', v_start_variance,

        'start_variance_status',
            private.classify_schedule_variance(
                v_start_variance
            ),

        'planned_completion_date',
            v_planned_completion,

        'actual_completion_date',
            v_project.actual_completion_date,

        'completion_variance_days',
            v_completion_variance,

        'completion_variance_status',
            private.classify_schedule_variance(
                v_completion_variance
            ),

        'planned_duration_days',
            v_planned_duration,

        'actual_duration_days',
            v_actual_duration,

        'duration_variance_days',
            v_duration_variance,

        'duration_variance_status',
            private.classify_schedule_variance(
                v_duration_variance
            ),

        'calculation_basis', 'calendar_days',

        'baseline_source', 'locked_planned_baselines'

    );

end;
$function$;


-- 5. Activity-level hierarchical variance dataset.
--
-- Includes eligible parent stages and nested sub-parts.
-- Excludes deleted and cancelled branches.

create function private.get_activity_schedule_variances(
    p_project_id uuid
)
returns table (

    activity_id uuid,

    parent_id uuid,

    activity_name text,

    hierarchy_path text,

    hierarchy_depth integer,

    hierarchy_order integer[],

    sort_order integer,

    is_main_stage boolean,

    is_leaf boolean,

    status public.activity_status,

    planned_completion_date date,

    actual_completion_date date,

    variance_days integer,

    variance_status text

)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_project public.projects;

begin

    v_project :=
        private.require_active_project(p_project_id);


    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Activity variance is available only for completed projects';

    end if;


    perform private.validate_completed_project_integrity(
        p_project_id
    );


    -- Validate original activity baselines before
    -- constructing the report dataset.

    if exists (

        select 1

        from private.get_eligible_activities(
            p_project_id
        ) e

        join public.activities a
            on a.id = e.id

        where a.planned_completion_date
            is distinct from

                private.get_report_planned_baseline(

                    p_project_id,

                    a.id,

                    'planned_completion'

                )

    ) then

        raise exception
            using
                errcode = '23514',
                message =
                    'Activity planned dates do not match locked baselines';

    end if;


    return query

    with recursive eligible as materialized (

        select a.*

        from private.get_eligible_activities(
            p_project_id
        ) e

        join public.activities a
            on a.id = e.id

    ),

    ordered_activities as materialized (

        select

            a.*,

            (
                row_number() over (

                    partition by a.parent_id

                    order by a.sort_order, a.id

                )
            )::integer as sibling_position

        from eligible a

    ),

    activity_tree as (

        -- Root stages.

        select

            a.id,

            a.parent_id,

            a.name,

            a.name::text as tree_path,

            0::integer as tree_depth,

            array[a.sibling_position]::integer[]
                as tree_order,

            a.sort_order,

            a.status,

            a.actual_completion_date

        from ordered_activities a

        where a.parent_id is null


        union all


        -- Arbitrarily nested sub-parts.

        select

            c.id,

            c.parent_id,

            c.name,

            (
                t.tree_path || ' / ' || c.name
            )::text,

            t.tree_depth + 1,

            array_append(
                t.tree_order,
                c.sibling_position
            ),

            c.sort_order,

            c.status,

            c.actual_completion_date

        from ordered_activities c

        join activity_tree t
            on c.parent_id = t.id

    ),

    baseline_data as materialized (

        select

            t.*,

            private.get_report_planned_baseline(

                p_project_id,

                t.id,

                'planned_completion'

            ) as baseline_date,

            not exists (

                select 1

                from eligible c

                where c.parent_id = t.id

            ) as leaf_activity

        from activity_tree t

    ),

    variance_data as (

        select

            b.*,

            private.calculate_schedule_variance(

                b.baseline_date,

                b.actual_completion_date

            ) as calculated_variance

        from baseline_data b

    )

    select

        v.id,

        v.parent_id,

        v.name,

        v.tree_path,

        v.tree_depth,

        v.tree_order,

        v.sort_order,

        v.parent_id is null,

        v.leaf_activity,

        v.status,

        v.baseline_date,

        v.actual_completion_date,

        v.calculated_variance,

        private.classify_schedule_variance(
            v.calculated_variance
        )

    from variance_data v

    order by v.tree_order;

end;
$function$;


-- 6. Aggregate variance statistics.
--
-- Main stages and leaf activities are summarized
-- separately to avoid hierarchy-related double counting.

create function private.get_schedule_variance_summary(
    p_project_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_project_variance jsonb;
    v_summary jsonb;

begin

    v_project_variance :=
        private.get_project_schedule_variance(
            p_project_id
        );


    with variance_rows as materialized (

        select v.*

        from private.get_activity_schedule_variances(
            p_project_id
        ) v

    ),

    statistical_groups as (

        select 'all_activities'::text as group_name

        union all

        select 'main_stages'

        union all

        select 'leaf_activities'

        union all

        select 'nested_subparts'

    ),

    grouped_statistics as (

        select

            g.group_name,

            count(v.activity_id)
                as total_count,

            count(v.variance_days)
                as measured_count,

            count(v.activity_id) filter (

                where v.variance_days < 0

            ) as early_count,

            count(v.activity_id) filter (

                where v.variance_days = 0

            ) as on_time_count,

            count(v.activity_id) filter (

                where v.variance_days > 0

            ) as delayed_count,

            count(v.activity_id) filter (

                where v.variance_days is null

            ) as unavailable_count,

            round(
                avg(v.variance_days),
                2
            ) as average_variance_days,

            max(v.variance_days) filter (

                where v.variance_days > 0

            ) as maximum_delay_days,

            max(-v.variance_days) filter (

                where v.variance_days < 0

            ) as maximum_early_days,

            coalesce(

                sum(v.variance_days) filter (

                    where v.variance_days > 0

                ),

                0

            ) as cumulative_delay_days,

            coalesce(

                sum(-v.variance_days) filter (

                    where v.variance_days < 0

                ),

                0

            ) as cumulative_early_days

        from statistical_groups g

        left join variance_rows v

            on (

                g.group_name = 'all_activities'

                or (

                    g.group_name = 'main_stages'

                    and v.is_main_stage

                )

                or (

                    g.group_name = 'leaf_activities'

                    and v.is_leaf

                )

                or (

                    g.group_name = 'nested_subparts'

                    and not v.is_main_stage

                )

            )

        group by g.group_name

    )

    select jsonb_object_agg(

        s.group_name,

        jsonb_build_object(

            'total_count',
                s.total_count,

            'measured_count',
                s.measured_count,

            'early_count',
                s.early_count,

            'on_time_count',
                s.on_time_count,

            'delayed_count',
                s.delayed_count,

            'unavailable_count',
                s.unavailable_count,

            'average_variance_days',
                s.average_variance_days,

            'maximum_delay_days',
                s.maximum_delay_days,

            'maximum_early_days',
                s.maximum_early_days,

            'cumulative_delay_days',
                s.cumulative_delay_days,

            'cumulative_early_days',
                s.cumulative_early_days,

            'on_time_or_early_percentage',

                case

                    when s.measured_count = 0
                        then null

                    else round(

                        (
                            s.early_count
                            + s.on_time_count
                        )::numeric

                        * 100

                        / s.measured_count,

                        2

                    )

                end

        )

    )

    into v_summary

    from grouped_statistics s;


    return jsonb_build_object(

        'project_id', p_project_id,

        'project_variance', v_project_variance,

        'activity_statistics', v_summary,

        'primary_activity_statistics_group',
            'leaf_activities',

        'calculation_basis', 'calendar_days'

    );

end;
$function$;


-- 7. Restrict all internal reporting functions.

revoke all on function
    private.calculate_schedule_variance(date, date)
from public, anon, authenticated;

revoke all on function
    private.classify_schedule_variance(integer)
from public, anon, authenticated;

revoke all on function
    private.get_report_planned_baseline(uuid, uuid, text)
from public, anon, authenticated;

revoke all on function
    private.get_project_schedule_variance(uuid)
from public, anon, authenticated;

revoke all on function
    private.get_activity_schedule_variances(uuid)
from public, anon, authenticated;

revoke all on function
    private.get_schedule_variance_summary(uuid)
from public, anon, authenticated;
