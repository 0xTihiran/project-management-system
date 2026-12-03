
-- ============================================================
-- Completed project report summary and graph datasets
-- Derive presentation datasets from a single report payload.
-- ============================================================


-- 1. Build report summary metrics.

create function private.build_report_summary(
    p_report jsonb
)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $function$
declare

    v_project jsonb;
    v_variance jsonb;
    v_leaf_statistics jsonb;

    v_total bigint;
    v_stages bigint;
    v_subparts bigint;
    v_completed bigint;
    v_cancelled bigint;
    v_cancelled_branch bigint;
    v_eligible bigint;
    v_eligible_completed bigint;

begin

    v_project := p_report -> 'project';

    v_variance :=
        p_report #> '{schedule_variance,project_variance}';

    v_leaf_statistics :=
        p_report #>
        '{schedule_variance,activity_statistics,leaf_activities}';


    select

        count(*),

        count(*) filter (
            where (a.value ->> 'is_main_stage')::boolean
        ),

        count(*) filter (
            where not
                (a.value ->> 'is_main_stage')::boolean
        ),

        count(*) filter (
            where a.value ->> 'status' = 'completed'
        ),

        count(*) filter (
            where a.value ->> 'status' = 'cancelled'
        ),

        count(*) filter (
            where
                (a.value ->> 'is_cancelled_branch')::boolean
        ),

        count(*) filter (
            where
                (a.value ->> 'is_variance_eligible')::boolean
        ),

        count(*) filter (
            where
                (a.value ->> 'is_variance_eligible')::boolean
            and a.value ->> 'status' = 'completed'
        )

    into

        v_total,
        v_stages,
        v_subparts,
        v_completed,
        v_cancelled,
        v_cancelled_branch,
        v_eligible,
        v_eligible_completed

    from jsonb_array_elements(
        p_report -> 'activities'
    ) a(value);


    return jsonb_build_object(

        'project_id', p_report -> 'project_id',

        'project_code', v_project -> 'project_code',

        'project_name', v_project -> 'name',

        'status', v_project -> 'status',

        'overall_progress',
            v_project -> 'overall_progress',

        'total_activities', v_total,

        'total_stages', v_stages,

        'total_subparts', v_subparts,

        'completed_activities', v_completed,

        'cancelled_activities', v_cancelled,

        'cancelled_branch_activities',
            v_cancelled_branch,

        'eligible_activities', v_eligible,

        'eligible_completed_activities',
            v_eligible_completed,

        'eligible_completion_percentage',

            case

                when v_eligible = 0 then null

                else round(
                    v_eligible_completed::numeric
                    * 100 / v_eligible,
                    2
                )

            end,

        'total_team_members',
            p_report #> '{team,total_team_count}',

        'planned_start_date',
            v_variance -> 'planned_start_date',

        'actual_start_date',
            v_variance -> 'actual_start_date',

        'planned_completion_date',
            v_variance -> 'planned_completion_date',

        'actual_completion_date',
            v_variance -> 'actual_completion_date',

        'start_variance_days',
            v_variance -> 'start_variance_days',

        'completion_variance_days',
            v_variance -> 'completion_variance_days',

        'completion_variance_status',
            v_variance -> 'completion_variance_status',

        'planned_duration_days',
            v_variance -> 'planned_duration_days',

        'actual_duration_days',
            v_variance -> 'actual_duration_days',

        'duration_variance_days',
            v_variance -> 'duration_variance_days',

        'total_leaf_activities',
            v_leaf_statistics -> 'total_count',

        'early_leaf_activities',
            v_leaf_statistics -> 'early_count',

        'on_time_leaf_activities',
            v_leaf_statistics -> 'on_time_count',

        'delayed_leaf_activities',
            v_leaf_statistics -> 'delayed_count',

        'average_leaf_variance_days',
            v_leaf_statistics -> 'average_variance_days',

        'maximum_leaf_delay_days',
            v_leaf_statistics -> 'maximum_delay_days',

        'maximum_leaf_early_days',
            v_leaf_statistics -> 'maximum_early_days',

        'on_time_or_early_percentage',

            v_leaf_statistics
                -> 'on_time_or_early_percentage',

        'closed_at',
            p_report #> '{closure,closed_at}',

        'closed_by_name',
            p_report #> '{closure,closed_by_name}'

    );

end;
$function$;


-- 2. Planned versus actual main stage completion.
--
-- Preserve stage sequence.
-- Dates are returned in ISO format.
-- Cancelled stages are excluded from the graph.

create function private.build_report_stage_date_graph(
    p_report jsonb
)
returns jsonb
language sql
immutable
set search_path = ''
as $function$

    with stages as (

        select

            a.value,

            row_number() over (
                order by a.ordinality
            ) as stage_number

        from jsonb_array_elements(
            p_report -> 'activities'
        ) with ordinality a(value, ordinality)

        where
            (a.value ->> 'is_main_stage')::boolean

        and
            (a.value ->> 'is_variance_eligible')::boolean

    )

    select jsonb_build_object(

        'chart_type', 'line',

        'x_axis', 'stage_sequence',

        'y_axis', 'completion_date',

        'date_format', 'YYYY-MM-DD',

        'connect_missing_values', false,

        'series', jsonb_build_array(

            jsonb_build_object(
                'key', 'planned_completion_date',
                'label', 'Planned completion'
            ),

            jsonb_build_object(
                'key', 'actual_completion_date',
                'label', 'Actual completion'
            )

        ),

        'data', coalesce(

            jsonb_agg(

                jsonb_build_object(

                    'stage_number', s.stage_number,

                    'activity_id',
                        s.value -> 'activity_id',

                    'stage_name',
                        s.value -> 'name',

                    'planned_completion_date',
                        s.value -> 'planned_completion_date',

                    'actual_completion_date',
                        s.value -> 'actual_completion_date',

                    'variance_days',
                        s.value -> 'variance_days',

                    'variance_status',
                        s.value -> 'variance_status'

                )

                order by s.stage_number

            ),

            '[]'::jsonb

        )

    )

    from stages s;

$function$;


-- 3. Signed activity variance graph.
--
-- Supported scopes:
-- main_stages
-- leaf_activities
-- nested_subparts
-- all_activities

create function private.build_report_variance_graph(
    p_report jsonb,
    p_scope text
)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $function$
declare

    v_data jsonb;

begin

    if p_scope is null

       or p_scope not in (

           'main_stages',
           'leaf_activities',
           'nested_subparts',
           'all_activities'

       )

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid report variance graph scope';

    end if;


    with report_activities as (

        select

            a.value,
            a.ordinality

        from jsonb_array_elements(
            p_report -> 'activities'
        ) with ordinality a(value, ordinality)

        where
            (a.value ->> 'is_variance_eligible')::boolean

    ),

    filtered_activities as (

        select a.*

        from report_activities a

        where

            p_scope = 'all_activities'

            or (

                p_scope = 'main_stages'

                and
                    (a.value ->> 'is_main_stage')::boolean

            )

            or (

                p_scope = 'leaf_activities'

                and not exists (

                    select 1

                    from report_activities c

                    where c.value ->> 'parent_id'
                        = a.value ->> 'activity_id'

                )

            )

            or (

                p_scope = 'nested_subparts'

                and not
                    (a.value ->> 'is_main_stage')::boolean

            )

    )

    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'activity_id',
                    a.value -> 'activity_id',

                'name',
                    a.value -> 'name',

                'hierarchy_path',
                    a.value -> 'hierarchy_path',

                'hierarchy_depth',
                    a.value -> 'hierarchy_depth',

                'hierarchy_order',
                    a.value -> 'hierarchy_order',

                'planned_completion_date',
                    a.value -> 'planned_completion_date',

                'actual_completion_date',
                    a.value -> 'actual_completion_date',

                'variance_days',
                    a.value -> 'variance_days',

                'variance_status',
                    a.value -> 'variance_status'

            )

            order by a.ordinality

        ),

        '[]'::jsonb

    )

    into v_data

    from filtered_activities a;


    return jsonb_build_object(

        'chart_type', 'bar',

        'scope', p_scope,

        'orientation', 'horizontal',

        'value_key', 'variance_days',

        'unit', 'calendar_days',

        'zero_reference', 0,

        'data', v_data

    );

end;
$function$;


-- 4. Completion performance distribution.
--
-- Leaf activities are the primary statistical group.

create function private.build_report_completion_distribution(
    p_report jsonb,
    p_scope text default 'leaf_activities'
)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $function$
declare

    v_statistics jsonb;

    v_total bigint;
    v_data jsonb;

begin

    if p_scope is null

       or p_scope not in (

           'main_stages',
           'leaf_activities',
           'nested_subparts',
           'all_activities'

       )

    then

        raise exception
            using
                errcode = '22023',
                message =
                    'Invalid completion distribution scope';

    end if;


    v_statistics :=

        p_report #>
        array[
            'schedule_variance',
            'activity_statistics',
            p_scope
        ];


    v_total :=
        (v_statistics ->> 'total_count')::bigint;


    with categories as (

        select *

        from (

            values

                (
                    1,
                    'early',
                    'Early',
                    'early_count'
                ),

                (
                    2,
                    'on_time',
                    'On time',
                    'on_time_count'
                ),

                (
                    3,
                    'delayed',
                    'Delayed',
                    'delayed_count'
                ),

                (
                    4,
                    'not_applicable',
                    'Not applicable',
                    'unavailable_count'
                )

        ) c(
            sort_order,
            category,
            label,
            count_key
        )

    ),

    distribution as (

        select

            c.*,

            coalesce(

                (
                    v_statistics ->> c.count_key
                )::bigint,

                0

            ) as category_count

        from categories c

    )

    select jsonb_agg(

        jsonb_build_object(

            'category', d.category,

            'label', d.label,

            'count', d.category_count,

            'percentage',

                case

                    when v_total = 0 then null

                    else round(

                        d.category_count::numeric
                        * 100 / v_total,

                        2

                    )

                end

        )

        order by d.sort_order

    )

    into v_data

    from distribution d;


    return jsonb_build_object(

        'chart_type', 'donut',

        'scope', p_scope,

        'total_count', v_total,

        'data', v_data

    );

end;
$function$;


-- 5. Combine all graph datasets.

create function private.build_report_graph_datasets(
    p_report jsonb
)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $function$
declare

    v_status_distribution jsonb;

    v_variance jsonb;

begin

    v_variance :=
        p_report #> '{schedule_variance,project_variance}';


    -- Preserve all existing activity statuses.
    -- This includes activities under cancelled branches.

    with status_categories as (

        select *

        from (

            values

                (1, 'not_started'),
                (2, 'in_progress'),
                (3, 'under_review'),
                (4, 'on_hold'),
                (5, 'blocked'),
                (6, 'completed'),
                (7, 'cancelled')

        ) s(sort_order, status)

    ),

    activity_counts as (

        select

            a.value ->> 'status' as status,

            count(*) as activity_count

        from jsonb_array_elements(
            p_report -> 'activities'
        ) a(value)

        group by a.value ->> 'status'

    )

    select jsonb_agg(

        jsonb_build_object(

            'status', s.status,

            'count',
                coalesce(a.activity_count, 0)

        )

        order by s.sort_order

    )

    into v_status_distribution

    from status_categories s

    left join activity_counts a
        on a.status = s.status;


    return jsonb_build_object(

        'stage_completion_dates',

            private.build_report_stage_date_graph(
                p_report
            ),

        'stage_variance',

            private.build_report_variance_graph(
                p_report,
                'main_stages'
            ),

        'leaf_activity_variance',

            private.build_report_variance_graph(
                p_report,
                'leaf_activities'
            ),

        'nested_subpart_variance',

            private.build_report_variance_graph(
                p_report,
                'nested_subparts'
            ),

        'completion_distribution',

            private.build_report_completion_distribution(
                p_report,
                'leaf_activities'
            ),

        'stage_completion_distribution',

            private.build_report_completion_distribution(
                p_report,
                'main_stages'
            ),

        'activity_status_distribution',

            jsonb_build_object(

                'chart_type', 'bar',

                'data', v_status_distribution

            ),

        'project_duration_comparison',

            jsonb_build_object(

                'chart_type', 'bar',

                'unit', 'calendar_days',

                'data', jsonb_build_array(

                    jsonb_build_object(

                        'category', 'planned',

                        'label', 'Planned duration',

                        'days',
                            v_variance
                                -> 'planned_duration_days'

                    ),

                    jsonb_build_object(

                        'category', 'actual',

                        'label', 'Actual duration',

                        'days',
                            v_variance
                                -> 'actual_duration_days'

                    )

                ),

                'variance_days',

                    v_variance
                        -> 'duration_variance_days'

            )

    );

end;
$function$;


-- 6. Complete report integration function.
--
-- Build the base report once, then derive all summary
-- metrics and graph datasets from that same payload.

create function private.build_complete_report_payload(
    p_project_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_report jsonb;

begin

    v_report :=
        private.build_completed_project_report_data(
            p_project_id
        );


    return v_report || jsonb_build_object(

        'summary',

            private.build_report_summary(
                v_report
            ),

        'graphs',

            private.build_report_graph_datasets(
                v_report
            )

    );

end;
$function$;


-- 7. Restrict all internal reporting functions.

revoke all on function
    private.build_report_summary(jsonb)
from public, anon, authenticated;

revoke all on function
    private.build_report_stage_date_graph(jsonb)
from public, anon, authenticated;

revoke all on function
    private.build_report_variance_graph(jsonb, text)
from public, anon, authenticated;

revoke all on function
    private.build_report_completion_distribution(jsonb, text)
from public, anon, authenticated;

revoke all on function
    private.build_report_graph_datasets(jsonb)
from public, anon, authenticated;

revoke all on function
    private.build_complete_report_payload(uuid)
from public, anon, authenticated;
