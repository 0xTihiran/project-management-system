
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_project uuid;
    v_stage uuid;

    v_today date := private.application_today();

    v_eligibility jsonb;
    v_variance jsonb;
    v_summary jsonb;

    v_updated_at timestamptz;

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


    -- TEST 01: Basic signed variance calculations.

    IF private.calculate_schedule_variance(
        v_today, v_today - 3
    ) IS DISTINCT FROM -3

    OR private.calculate_schedule_variance(
        v_today, v_today
    ) IS DISTINCT FROM 0

    OR private.calculate_schedule_variance(
        v_today, v_today + 5
    ) IS DISTINCT FROM 5

    OR private.calculate_schedule_variance(
        v_today, null::date
    ) IS NOT NULL

    OR private.classify_schedule_variance(-3)
        IS DISTINCT FROM 'early'

    OR private.classify_schedule_variance(0)
        IS DISTINCT FROM 'on_time'

    OR private.classify_schedule_variance(5)
        IS DISTINCT FROM 'delayed'

    OR private.classify_schedule_variance(null)
        IS DISTINCT FROM 'not_applicable'

    THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Variance calculation';

    END IF;


    RAISE NOTICE
        'TEST 01 PASS: Signed variance calculations';


    -- Create a temporary project with nested activities.
    --
    -- Expected leaf variances:
    -- A = -3
    -- B =  0
    -- C = +4
    -- D = +5

    v_project := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code',

                    'VARIANCE-TEST-' ||
                    gen_random_uuid()::text,

                'name',
                    'Schedule Variance Verification',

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

                    'name', 'Implementation Stage',

                    'status', 'in_progress',

                    'planned_completion_date',
                        v_today - 4,

                    'children', jsonb_build_array(

                        jsonb_build_object(

                            'name', 'Activity A',

                            'status', 'completed',

                            'planned_completion_date',
                                v_today - 10,

                            'actual_completion_date',
                                v_today - 13

                        ),

                        jsonb_build_object(

                            'name', 'Activity B',

                            'status', 'completed',

                            'planned_completion_date',
                                v_today - 8,

                            'actual_completion_date',
                                v_today - 8

                        ),

                        jsonb_build_object(

                            'name', 'Activity C',

                            'status', 'completed',

                            'planned_completion_date',
                                v_today - 6,

                            'actual_completion_date',
                                v_today - 2

                        ),

                        jsonb_build_object(

                            'name', 'Activity D',

                            'status', 'completed',

                            'planned_completion_date',
                                v_today - 6,

                            'actual_completion_date',
                                v_today - 1

                        ),

                        jsonb_build_object(

                            'name', 'Cancelled Activity',

                            'status', 'cancelled',

                            'planned_completion_date',
                                v_today - 20

                        )

                    )

                )

            )

        )

    );


    -- TEST 02: Variance blocked before project completion.

    BEGIN

        PERFORM private.get_project_schedule_variance(
            v_project
        );

    EXCEPTION

        WHEN SQLSTATE '22023' THEN
            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Incomplete project variance';

    END IF;


    RAISE NOTICE
        'TEST 02 PASS: Completed-only variance enforced';


    -- Complete parent stage.

    SELECT id, updated_at

    INTO STRICT v_stage, v_updated_at

    FROM public.activities

    WHERE project_id = v_project

      AND parent_id IS NULL;


    PERFORM public.update_activity(

        v_project,

        v_stage,

        jsonb_build_object(

            'status', 'completed',

            'actual_completion_date', v_today

        ),

        v_updated_at,

        'Variance verification: complete parent stage'

    );


    -- Complete project.

    v_eligibility :=
        public.get_project_completion_eligibility(
            v_project
        );


    PERFORM public.complete_project(

        v_project,

        v_today,

        jsonb_build_object(

            'executive_summary',

            'Schedule variance calculation verification.'

        ),

        v_eligibility ->> 'snapshot_token'

    );


    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;


    -- TEST 03: Project-level variance.
    --
    -- Start variance: +2 days
    -- Completion variance: +5 days
    -- Planned duration: 25 days
    -- Actual duration: 28 days
    -- Duration variance: +3 days

    v_variance :=
        private.get_project_schedule_variance(
            v_project
        );


    IF (
        v_variance ->> 'start_variance_days'
    )::integer IS DISTINCT FROM 2

    OR (
        v_variance ->> 'completion_variance_days'
    )::integer IS DISTINCT FROM 5

    OR (
        v_variance ->> 'planned_duration_days'
    )::integer IS DISTINCT FROM 25

    OR (
        v_variance ->> 'actual_duration_days'
    )::integer IS DISTINCT FROM 28

    OR (
        v_variance ->> 'duration_variance_days'
    )::integer IS DISTINCT FROM 3

    OR v_variance ->> 'completion_variance_status'
        IS DISTINCT FROM 'delayed'

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Project variance: %',
            v_variance;

    END IF;


    RAISE NOTICE
        'TEST 03 PASS: Project variance and duration';


    -- TEST 04: Original planned baseline retrieval.

    IF private.get_report_planned_baseline(

        v_project,

        null::uuid,

        'planned_completion'

    ) IS DISTINCT FROM v_today - 5

    OR private.get_report_planned_baseline(

        v_project,

        v_stage,

        'planned_completion'

    ) IS DISTINCT FROM v_today - 4

    THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Locked baseline retrieval';

    END IF;


    RAISE NOTICE
        'TEST 04 PASS: Original locked baselines';


    -- TEST 05: Hierarchical variance and cancellation.

    IF (

        SELECT count(*)

        FROM private.get_activity_schedule_variances(
            v_project
        )

    ) IS DISTINCT FROM 5::bigint

    OR (

        SELECT count(*)

        FROM private.get_activity_schedule_variances(
            v_project
        ) v

        WHERE v.is_leaf = true

          AND v.hierarchy_depth = 1

    ) IS DISTINCT FROM 4::bigint

    OR EXISTS (

        SELECT 1

        FROM private.get_activity_schedule_variances(
            v_project
        ) v

        WHERE v.activity_name = 'Cancelled Activity'

    )

    OR NOT EXISTS (

        SELECT 1

        FROM private.get_activity_schedule_variances(
            v_project
        ) v

        WHERE v.activity_id = v_stage

          AND v.is_main_stage = true

          AND v.is_leaf = false

          AND v.variance_days = 4

    )

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Hierarchical variance';

    END IF;


    RAISE NOTICE
        'TEST 05 PASS: Hierarchy and cancellation exclusion';


    -- TEST 06: Leaf activity statistics.

    v_summary :=
        private.get_schedule_variance_summary(
            v_project
        );


    IF (

        v_summary #>>
        '{activity_statistics,leaf_activities,total_count}'

    )::integer IS DISTINCT FROM 4

    OR (

        v_summary #>>
        '{activity_statistics,leaf_activities,early_count}'

    )::integer IS DISTINCT FROM 1

    OR (

        v_summary #>>
        '{activity_statistics,leaf_activities,on_time_count}'

    )::integer IS DISTINCT FROM 1

    OR (

        v_summary #>>
        '{activity_statistics,leaf_activities,delayed_count}'

    )::integer IS DISTINCT FROM 2

    OR (

        v_summary #>>
        '{activity_statistics,leaf_activities,average_variance_days}'

    )::numeric IS DISTINCT FROM 1.50

    OR (

        v_summary #>>
        '{activity_statistics,leaf_activities,maximum_delay_days}'

    )::integer IS DISTINCT FROM 5

    OR (

        v_summary #>>
        '{activity_statistics,leaf_activities,maximum_early_days}'

    )::integer IS DISTINCT FROM 3

    OR (

        v_summary #>>
        '{activity_statistics,leaf_activities,cumulative_delay_days}'

    )::integer IS DISTINCT FROM 9

    OR (

        v_summary #>>
        '{activity_statistics,leaf_activities,on_time_or_early_percentage}'

    )::numeric IS DISTINCT FROM 50

    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Variance statistics: %',
            v_summary;

    END IF;


    RAISE NOTICE
        'TEST 06 PASS: Aggregated variance statistics';


    -- TEST 07: Main stage statistics remain separate.

    IF (

        v_summary #>>
        '{activity_statistics,main_stages,total_count}'

    )::integer IS DISTINCT FROM 1

    OR (

        v_summary #>>
        '{activity_statistics,main_stages,average_variance_days}'

    )::numeric IS DISTINCT FROM 4

    THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Main stage statistics';

    END IF;


    RAISE NOTICE
        'TEST 07 PASS: Separate stage statistics';


    -- TEST 08: Actual date corrections update variance.
    -- Original planned dates must remain unchanged.

    SELECT updated_at

    INTO STRICT v_updated_at

    FROM public.projects

    WHERE id = v_project;


    PERFORM public.update_project(

        v_project,

        jsonb_build_object(

            'actual_start_date',
                v_today - 29

        ),

        v_updated_at,

        'Variance verification: actual start correction'

    );


    v_variance :=
        private.get_project_schedule_variance(
            v_project
        );


    IF (
        v_variance ->> 'start_variance_days'
    )::integer IS DISTINCT FROM 1

    OR (
        v_variance ->> 'duration_variance_days'
    )::integer IS DISTINCT FROM 4

    OR (
        v_variance ->> 'completion_variance_days'
    )::integer IS DISTINCT FROM 5

    OR (
        v_variance ->> 'planned_start_date'
    )::date IS DISTINCT FROM v_today - 30

    THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: Variance recalculation';

    END IF;


    SET CONSTRAINTS ALL IMMEDIATE;


    RAISE NOTICE
        'TEST 08 PASS: Actual date correction integration';


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 8 SCHEDULE VARIANCE CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$test$;

ROLLBACK;
