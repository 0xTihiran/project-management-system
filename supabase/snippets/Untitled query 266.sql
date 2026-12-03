
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_project uuid;
    v_activity uuid;

    v_today date := private.application_today();
    v_updated_at timestamptz;

    v_eligibility jsonb;
    v_result jsonb;
    v_dashboard jsonb;
    v_notifications jsonb;

    v_token text;
    v_blocked boolean := false;

BEGIN

    -- Authenticate test Project Manager.

    SELECT p.id INTO STRICT v_pm

    FROM public.profiles p

    JOIN auth.users u
        ON u.id = p.id

    WHERE u.email = 'pm.test@example.com'
      AND p.role = 'project_manager'
      AND p.is_active = true;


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


    -- Create temporary project with one incomplete stage.

    v_project := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code',
                    'CLOSURE-TEST-' ||
                    gen_random_uuid()::text,

                'name',
                    'Project Closure Verification',

                'status', 'in_progress',

                'planned_start_date', v_today - 30,

                'planned_completion_date', v_today - 3,

                'actual_start_date', v_today - 28

            ),

            'activities', jsonb_build_array(

                jsonb_build_object(

                    'name', 'Final Implementation',

                    'status', 'in_progress',

                    'progress', 80,

                    'planned_completion_date',
                        v_today - 5

                )

            )

        )
    );


    SELECT id, updated_at
    INTO STRICT v_activity, v_updated_at

    FROM public.activities

    WHERE project_id = v_project;


    -- TEST 01: Incomplete project is not eligible.

    v_eligibility :=
        public.get_project_completion_eligibility(
            v_project
        );

    IF (v_eligibility ->> 'can_complete')::boolean
        IS DISTINCT FROM false
    THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Incomplete project eligible';

    END IF;

    RAISE NOTICE
        'TEST 01 PASS: Incomplete project blocked';


    -- TEST 02: Premature completion rejected.

    BEGIN

        PERFORM public.complete_project(

            v_project,

            v_today,

            jsonb_build_object(
                'executive_summary',
                'Premature completion attempt'
            ),

            v_eligibility ->> 'snapshot_token'

        );

    EXCEPTION

        WHEN SQLSTATE '23514' THEN
            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Premature completion accepted';

    END IF;

    RAISE NOTICE
        'TEST 02 PASS: Completion validation enforced';


    -- TEST 03: Complete the outstanding activity.

    PERFORM public.update_activity(

        v_project,

        v_activity,

        jsonb_build_object(

            'status', 'completed',

            'progress', 100,

            'actual_completion_date', v_today - 1

        ),

        v_updated_at,

        'Closure verification: complete activity'

    );


    v_eligibility :=
        public.get_project_completion_eligibility(
            v_project
        );


    IF (v_eligibility ->> 'can_complete')::boolean
        IS DISTINCT FROM true
    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Project remains ineligible: %',
            v_eligibility;

    END IF;

    RAISE NOTICE
        'TEST 03 PASS: Project eligible for completion';


    -- TEST 04: Complete project with closure details.

    v_token := v_eligibility ->> 'snapshot_token';

    v_result := public.complete_project(

        v_project,

        v_today,

        jsonb_build_object(

            'executive_summary',
                'Project successfully completed.',

            'achievements',
                'All eligible activities delivered.',

            'challenges',
                'Minor scheduling delays.',

            'lessons_learned',
                'Improve early coordination.',

            'recommendations',
                'Maintain regular progress reviews.',

            'final_remarks',
                'Project formally closed.'

        ),

        v_token,

        'Closure verification: complete project'

    );


    IF (v_result ->> 'completed')::boolean
        IS DISTINCT FROM true

    OR v_result ->> 'status'
        IS DISTINCT FROM 'completed'

    OR (v_result ->> 'overall_progress')::numeric
        IS DISTINCT FROM 100

    OR (v_result ->> 'report_eligible')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Completion result incorrect';

    END IF;

    RAISE NOTICE
        'TEST 04 PASS: Project completed successfully';


    -- TEST 05: Preserve planned baseline dates.

    IF NOT EXISTS (

        SELECT 1
        FROM public.projects

        WHERE id = v_project

          AND planned_start_date = v_today - 30

          AND planned_completion_date = v_today - 3

          AND actual_completion_date = v_today

          AND status = 'completed'

    ) THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Project dates incorrect';

    END IF;


    IF NOT EXISTS (

        SELECT 1
        FROM public.planned_baselines

        WHERE project_id = v_project

          AND activity_id IS NULL

          AND date_type = 'planned_completion'

          AND planned_date = v_today - 3

    ) THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Planned baseline not preserved';

    END IF;

    RAISE NOTICE
        'TEST 05 PASS: Planned dates preserved';


    -- TEST 06: Retrieve and edit closure details.

    v_result :=
        public.get_project_closure_details(
            v_project
        );


    IF (v_result ->> 'has_closure')::boolean
        IS DISTINCT FROM true
    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Closure record missing';

    END IF;


    v_result :=
        public.update_project_closure_details(

            v_project,

            jsonb_build_object(
                'final_remarks',
                'Updated final closure remarks.'
            ),

            (
                v_result #>> '{closure,updated_at}'
            )::timestamptz,

            'Closure verification: revise remarks'

        );


    IF v_result #>> '{closure,final_remarks}'
        IS DISTINCT FROM 'Updated final closure remarks.'
    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Closure update failed';

    END IF;

    RAISE NOTICE
        'TEST 06 PASS: Closure details editable';


    -- TEST 07: Dashboard reflects completed status.

    v_dashboard :=
        public.get_project_dashboard(v_project);


    IF v_dashboard #>> '{summary,schedule_health}'
        IS DISTINCT FROM 'completed'

    OR (
        v_dashboard #>> '{summary,overall_progress}'
    )::numeric IS DISTINCT FROM 100

    THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Dashboard state incorrect';

    END IF;

    RAISE NOTICE
        'TEST 07 PASS: Dashboard integration';


    -- TEST 08: Completed project excluded from reminders.

    PERFORM public.update_deadline_notification_preference(
        true
    );

    v_notifications :=
        public.get_deadline_notifications(100);


    IF EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_notifications -> 'notifications'
        ) n(value)

        WHERE n.value ->> 'project_id'
            = v_project::text

    ) THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: Completed project notification';

    END IF;

    RAISE NOTICE
        'TEST 08 PASS: Deadline notifications stopped';


    -- TEST 09: Completion Audit History.

    IF NOT EXISTS (

        SELECT 1
        FROM public.audit_logs

        WHERE project_id = v_project

          AND entity_type = 'project'

          AND after_data ->> 'status' = 'completed'

          AND reason =
                'Closure verification: complete project'

    ) THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Completion audit missing';

    END IF;

    RAISE NOTICE
        'TEST 09 PASS: Completion Audit History';


    -- Execute deferred integrity constraints.

    SET CONSTRAINTS ALL IMMEDIATE;


    RAISE NOTICE '====================================';

    RAISE NOTICE
        'ALL 9 PROJECT COMPLETION CHECKS PASSED';

    RAISE NOTICE '====================================';

END;
$test$;

ROLLBACK;
