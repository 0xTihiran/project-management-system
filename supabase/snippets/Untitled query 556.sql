
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_project uuid;
    v_stage uuid;

    v_today date := private.application_today();

    v_updated_at timestamptz;

    v_eligibility jsonb;
    v_report jsonb;
    v_summary jsonb;
    v_graphs jsonb;

    v_blocked boolean := false;

BEGIN

    SELECT p.id INTO STRICT v_pm

    FROM public.profiles p

    JOIN auth.users u
        ON u.id = p.id

    WHERE u.email = 'pm.test@example.com'
      AND p.is_active = true
      AND p.role = 'project_manager';


    PERFORM set_config(
        'request.jwt.claim.sub',
        v_pm::text,
        true
    );

    PERFORM set_config(

        'request.jwt.claims',

        jsonb_build_object(
            'sub', v_pm,
            'role', 'authenticated'
        )::text,

        true

    );


    -- Temporary project fixture.
    --
    -- Stage A: -2 days
    -- Stage B: +4 days
    --
    -- Eligible leaves:
    -- Stage A: -2 days
    -- Activity B1: 0 days
    -- Activity B2: +4 days
    --
    -- Cancelled Activity B3 excluded from graphs.

    v_project := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code',

                    'REPORT-GRAPH-' ||
                    gen_random_uuid()::text,

                'name',
                    'Report Graph Verification',

                'status', 'in_progress',

                'planned_start_date',
                    v_today - 30,

                'actual_start_date',
                    v_today - 28,

                'planned_completion_date',
                    v_today - 5

            ),

            'activities', jsonb_build_array(

                jsonb_build_object(

                    'name', 'Stage A',

                    'status', 'completed',

                    'planned_completion_date',
                        v_today - 20,

                    'actual_completion_date',
                        v_today - 22

                ),

                jsonb_build_object(

                    'name', 'Stage B',

                    'status', 'in_progress',

                    'planned_completion_date',
                        v_today - 4,

                    'children', jsonb_build_array(

                        jsonb_build_object(

                            'name', 'Activity B1',

                            'status', 'completed',

                            'planned_completion_date',
                                v_today - 10,

                            'actual_completion_date',
                                v_today - 10

                        ),

                        jsonb_build_object(

                            'name', 'Activity B2',

                            'status', 'completed',

                            'planned_completion_date',
                                v_today - 5,

                            'actual_completion_date',
                                v_today - 1

                        ),

                        jsonb_build_object(

                            'name', 'Activity B3',

                            'status', 'cancelled',

                            'planned_completion_date',
                                v_today - 8

                        )

                    )

                )

            )

        )

    );


    -- TEST 01: Completed-only restriction.

    BEGIN

        PERFORM private.build_complete_report_payload(
            v_project
        );

    EXCEPTION

        WHEN SQLSTATE '22023' THEN
            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Incomplete report permitted';

    END IF;


    RAISE NOTICE
        'TEST 01 PASS: Completed-only restriction';


    -- Complete parent stage.

    SELECT id, updated_at

    INTO STRICT v_stage, v_updated_at

    FROM public.activities

    WHERE project_id = v_project
      AND name = 'Stage B';


    PERFORM public.update_activity(

        v_project,

        v_stage,

        jsonb_build_object(

            'status', 'completed',

            'actual_completion_date', v_today

        ),

        v_updated_at,

        'Graph verification: complete stage'

    );


    v_eligibility :=
        public.get_project_completion_eligibility(
            v_project
        );


    PERFORM public.complete_project(

        v_project,

        v_today,

        jsonb_build_object(

            'executive_summary',

            'Report summary and graph verification.'

        ),

        v_eligibility ->> 'snapshot_token'

    );


    SET CONSTRAINTS ALL IMMEDIATE;


    v_report :=
        private.build_complete_report_payload(
            v_project
        );

    v_summary := v_report -> 'summary';

    v_graphs := v_report -> 'graphs';


    -- TEST 02: Report summary.

    IF (
        v_summary ->> 'overall_progress'
    )::numeric IS DISTINCT FROM 100

    OR (
        v_summary ->> 'total_activities'
    )::integer IS DISTINCT FROM 5

    OR (
        v_summary ->> 'total_stages'
    )::integer IS DISTINCT FROM 2

    OR (
        v_summary ->> 'total_subparts'
    )::integer IS DISTINCT FROM 3

    OR (
        v_summary ->> 'completed_activities'
    )::integer IS DISTINCT FROM 4

    OR (
        v_summary ->> 'cancelled_activities'
    )::integer IS DISTINCT FROM 1

    OR (
        v_summary ->> 'eligible_completion_percentage'
    )::numeric IS DISTINCT FROM 100

    OR (
        v_summary ->> 'completion_variance_days'
    )::integer IS DISTINCT FROM 5

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Report summary: %',
            v_summary;

    END IF;


    RAISE NOTICE
        'TEST 02 PASS: Report summary metrics';


    -- TEST 03: Planned and actual stage date series.

    IF jsonb_array_length(

        v_graphs #>
        '{stage_completion_dates,data}'

    ) IS DISTINCT FROM 2

    OR v_graphs #>>
        '{stage_completion_dates,data,0,stage_name}'

        IS DISTINCT FROM 'Stage A'

    OR (

        v_graphs #>>
        '{stage_completion_dates,data,0,planned_completion_date}'

    )::date IS DISTINCT FROM v_today - 20

    OR (

        v_graphs #>>
        '{stage_completion_dates,data,0,actual_completion_date}'

    )::date IS DISTINCT FROM v_today - 22

    OR v_graphs #>>
        '{stage_completion_dates,data,1,stage_name}'

        IS DISTINCT FROM 'Stage B'

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Stage completion date graph';

    END IF;


    RAISE NOTICE
        'TEST 03 PASS: Planned and actual date series';


    -- TEST 04: Signed stage variance graph.

    IF (

        v_graphs #>>
        '{stage_variance,data,0,variance_days}'

    )::integer IS DISTINCT FROM -2

    OR (

        v_graphs #>>
        '{stage_variance,data,1,variance_days}'

    )::integer IS DISTINCT FROM 4

    OR (

        v_graphs #>>
        '{stage_variance,zero_reference}'

    )::integer IS DISTINCT FROM 0

    THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Signed stage variance';

    END IF;


    RAISE NOTICE
        'TEST 04 PASS: Signed stage variance graph';


    -- TEST 05: Leaf and nested activity datasets.

    IF jsonb_array_length(

        v_graphs #>
        '{leaf_activity_variance,data}'

    ) IS DISTINCT FROM 3

    OR jsonb_array_length(

        v_graphs #>
        '{nested_subpart_variance,data}'

    ) IS DISTINCT FROM 2

    OR EXISTS (

        SELECT 1

        FROM jsonb_array_elements(

            v_graphs #>
            '{leaf_activity_variance,data}'

        ) a(value)

        WHERE a.value ->> 'name'
            IN ('Stage B', 'Activity B3')

    )

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Leaf or nested graph';

    END IF;


    RAISE NOTICE
        'TEST 05 PASS: Hierarchy and cancellation handling';


    -- TEST 06: Completion distribution.
    -- One early, one on-time, one delayed.

    IF (

        v_graphs #>>
        '{completion_distribution,total_count}'

    )::integer IS DISTINCT FROM 3

    OR (

        v_graphs #>>
        '{completion_distribution,data,0,count}'

    )::integer IS DISTINCT FROM 1

    OR (

        v_graphs #>>
        '{completion_distribution,data,1,count}'

    )::integer IS DISTINCT FROM 1

    OR (

        v_graphs #>>
        '{completion_distribution,data,2,count}'

    )::integer IS DISTINCT FROM 1

    OR (

        v_summary ->> 'on_time_or_early_percentage'

    )::numeric IS DISTINCT FROM 66.67

    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Completion distribution';

    END IF;


    RAISE NOTICE
        'TEST 06 PASS: Completion performance distribution';


    -- TEST 07: Project duration comparison.

    IF (

        v_graphs #>>
        '{project_duration_comparison,data,0,days}'

    )::integer IS DISTINCT FROM 25

    OR (

        v_graphs #>>
        '{project_duration_comparison,data,1,days}'

    )::integer IS DISTINCT FROM 28

    OR (

        v_graphs #>>
        '{project_duration_comparison,variance_days}'

    )::integer IS DISTINCT FROM 3

    THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Project duration comparison';

    END IF;


    RAISE NOTICE
        'TEST 07 PASS: Project duration comparison';


    -- TEST 08: Status distribution and access restrictions.

    IF (

        v_graphs #>>
        '{activity_status_distribution,data,5,count}'

    )::integer IS DISTINCT FROM 4

    OR (

        v_graphs #>>
        '{activity_status_distribution,data,6,count}'

    )::integer IS DISTINCT FROM 1

    OR has_function_privilege(

        'authenticated',

        'private.build_complete_report_payload(uuid)',

        'EXECUTE'

    )

    OR has_function_privilege(

        'anon',

        'private.build_complete_report_payload(uuid)',

        'EXECUTE'

    )

    THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: Status distribution or permissions';

    END IF;


    RAISE NOTICE
        'TEST 08 PASS: Status distribution and permissions';


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 8 REPORT SUMMARY AND GRAPH CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$test$;

ROLLBACK;
