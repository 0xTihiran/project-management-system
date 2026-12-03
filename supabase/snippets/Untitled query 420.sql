
BEGIN;

DO $integration$
DECLARE

    v_pm uuid;
    v_tet uuid;
    v_pm2 uuid;

    v_project uuid;
    v_stage uuid;
    v_activity uuid;

    v_today date := private.application_today();

    v_portfolio_before jsonb;
    v_portfolio_after jsonb;
    v_dashboard jsonb;
    v_eligibility jsonb;
    v_result jsonb;

    v_updated_at timestamptz;
    v_token text;

    v_blocked boolean;

BEGIN

    -- Resolve existing test accounts.

    SELECT p.id INTO STRICT v_pm
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.is_active = true
      AND p.role = 'project_manager';

    SELECT p.id INTO STRICT v_tet
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'tet.test@example.com'
      AND p.is_active = true
      AND p.role = 'technical_evaluation_team';

    SELECT p.id INTO STRICT v_pm2
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm2.test@example.com'
      AND p.is_active = true
      AND p.role = 'project_manager';


    -- Authenticate primary Project Manager.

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


    v_portfolio_before :=
        public.get_portfolio_dashboard();


    -- TEST 01: Atomic project creation.
    -- Includes team, reminders, custom fields
    -- and nested activities.

    v_project := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code',
                    'INTEGRATION-' ||
                    gen_random_uuid()::text,

                'name',
                    'Business Logic Integration Project',

                'status', 'in_progress',
                'priority', 'high',

                'planned_start_date', v_today - 30,
                'planned_completion_date', v_today + 5,
                'actual_start_date', v_today - 28
            ),

            'team_members', jsonb_build_array(
                jsonb_build_object(
                    'user_id', v_tet
                )
            ),

            'reminder_settings', jsonb_build_object(
                'is_enabled', true,
                'reminder_days', 7,
                'notify_due_soon', true,
                'notify_due_today', true,
                'notify_overdue', true
            ),

            'custom_field_definitions',
                jsonb_build_array(

                    jsonb_build_object(
                        'field_key', 'reference',
                        'field_label', 'Required Reference',
                        'field_type', 'text',
                        'field_scope', 'both',
                        'is_required', true
                    )

                ),

            'custom_fields', jsonb_build_object(
                'reference', 'INTEGRATION-REF'
            ),

            'activities', jsonb_build_array(

                jsonb_build_object(
                    'name', 'Implementation Stage',
                    'status', 'in_progress',

                    'planned_completion_date',
                        v_today + 3,

                    'custom_fields', jsonb_build_object(
                        'reference', 'STAGE-REF'
                    ),

                    'children', jsonb_build_array(

                        jsonb_build_object(
                            'name', 'Technical Activity',
                            'status', 'in_progress',
                            'progress', 60,

                            'planned_completion_date',
                                v_today + 2,

                            'custom_fields',
                                jsonb_build_object(
                                    'reference',
                                    'ACTIVITY-REF'
                                )
                        )

                    )
                )

            )

        )
    );


    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;


    SELECT id INTO STRICT v_stage
    FROM public.activities
    WHERE project_id = v_project
      AND parent_id IS NULL;

    SELECT id INTO STRICT v_activity
    FROM public.activities
    WHERE project_id = v_project
      AND parent_id = v_stage;


    RAISE NOTICE
        'TEST 01 PASS: Atomic project creation';


    -- TEST 02: Recursive progress and project dashboard.

    v_dashboard :=
        public.get_project_dashboard(v_project);

    IF (
        v_dashboard #>> '{summary,overall_progress}'
    )::numeric IS DISTINCT FROM 60

    OR (
        v_dashboard #>> '{summary,total_activities}'
    )::integer IS DISTINCT FROM 2

    OR (
        v_dashboard #>> '{summary,total_stages}'
    )::integer IS DISTINCT FROM 1

    OR (
        v_dashboard #>> '{summary,total_subparts}'
    )::integer IS DISTINCT FROM 1

    OR v_dashboard #>> '{summary,schedule_health}'
        IS DISTINCT FROM 'due_soon'

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Project dashboard metrics';

    END IF;


    RAISE NOTICE
        'TEST 02 PASS: Recursive dashboard metrics';


    -- TEST 03: Portfolio aggregation.

    v_portfolio_after :=
        public.get_portfolio_dashboard();

    IF (
        v_portfolio_after #>> '{summary,total_projects}'
    )::bigint IS DISTINCT FROM (

        (
            v_portfolio_before
                #>> '{summary,total_projects}'
        )::bigint + 1

    )

    OR (
        v_portfolio_after #>> '{summary,in_progress}'
    )::bigint IS DISTINCT FROM (

        (
            v_portfolio_before
                #>> '{summary,in_progress}'
        )::bigint + 1

    )

    OR (
        v_portfolio_after #>> '{summary,due_soon}'
    )::bigint IS DISTINCT FROM (

        (
            v_portfolio_before
                #>> '{summary,due_soon}'
        )::bigint + 1

    )

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Portfolio aggregation';

    END IF;


    RAISE NOTICE
        'TEST 03 PASS: Portfolio aggregation';


    -- TEST 04: Main project notification eligibility.

    PERFORM
        public.update_deadline_notification_preference(
            true
        );

    v_result :=
        public.get_deadline_notifications(100);

    IF NOT EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_result -> 'notifications'
        ) n(value)

        WHERE n.value ->> 'project_id'
            = v_project::text

          AND n.value ->> 'notification_type'
            = 'project_due_soon'

          AND (n.value ->> 'progress')::numeric
            = 60

    ) THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Deadline notification';

    END IF;


    RAISE NOTICE
        'TEST 04 PASS: Deadline notification integration';


    -- TEST 05: Planned baseline protection.

    SELECT updated_at
    INTO STRICT v_updated_at
    FROM public.projects
    WHERE id = v_project;

    v_blocked := false;

    BEGIN

        PERFORM public.update_project(
            v_project,

            jsonb_build_object(
                'planned_completion_date',
                v_today + 30
            ),

            v_updated_at,

            'Integration baseline verification'
        );

    EXCEPTION

        WHEN SQLSTATE '23514' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Planned date changed';

    END IF;


    RAISE NOTICE
        'TEST 05 PASS: Planned baseline protected';


    -- TEST 06: Assigned TET member can read
    -- but cannot modify project information.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_tet::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_tet,
            'role', 'authenticated'
        )::text,
        true
    );


    v_dashboard :=
        public.get_project_dashboard(v_project);

    IF (
        v_dashboard ->> 'can_manage_project'
    )::boolean IS DISTINCT FROM false

    OR (
        v_dashboard #>> '{summary,overall_progress}'
    )::numeric IS DISTINCT FROM 60

    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: TET dashboard permissions';

    END IF;


    v_blocked := false;

    BEGIN

        PERFORM public.update_project(

            v_project,

            jsonb_build_object(
                'name', 'Unauthorized TET modification'
            ),

            v_updated_at,

            'Unauthorized integration attempt'

        );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: TET modification permitted';

    END IF;


    RAISE NOTICE
        'TEST 06 PASS: TET read-only authorization';


    -- TEST 07: Unassigned PM cannot access project.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_pm2::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_pm2,
            'role', 'authenticated'
        )::text,
        true
    );


    v_blocked := false;

    BEGIN

        PERFORM public.get_project_dashboard(
            v_project
        );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Unauthorized project access';

    END IF;


    RAISE NOTICE
        'TEST 07 PASS: Project access isolation';


    -- Restore primary Project Manager.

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


    -- TEST 08: Complete child activity and parent stage.

    SELECT updated_at
    INTO STRICT v_updated_at
    FROM public.activities
    WHERE id = v_activity;


    PERFORM public.update_activity(

        v_project,
        v_activity,

        jsonb_build_object(
            'status', 'completed',
            'progress', 100,
            'actual_completion_date', v_today - 1
        ),

        v_updated_at,

        'Integration: complete child activity'

    );


    SELECT updated_at
    INTO STRICT v_updated_at
    FROM public.activities
    WHERE id = v_stage;


    PERFORM public.update_activity(

        v_project,
        v_stage,

        jsonb_build_object(
            'status', 'completed',
            'actual_completion_date', v_today
        ),

        v_updated_at,

        'Integration: complete parent stage'

    );


    v_eligibility :=
        public.get_project_completion_eligibility(
            v_project
        );


    IF (
        v_eligibility ->> 'can_complete'
    )::boolean IS DISTINCT FROM true

    OR (
        v_eligibility ->> 'overall_progress'
    )::numeric IS DISTINCT FROM 100

    THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: Completion eligibility: %',
            v_eligibility;

    END IF;


    RAISE NOTICE
        'TEST 08 PASS: Hierarchical completion';


    -- TEST 09: Complete project and verify
    -- dashboard, reporting and reminder integration.

    v_token :=
        v_eligibility ->> 'snapshot_token';


    v_result := public.complete_project(

        v_project,

        v_today,

        jsonb_build_object(

            'executive_summary',
                'Business logic integration completed.',

            'achievements',
                'All project activities completed.',

            'lessons_learned',
                'Integrated business rules verified.'

        ),

        v_token,

        'Integration: complete project'

    );


    IF (
        v_result ->> 'report_eligible'
    )::boolean IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Report eligibility';

    END IF;


    v_dashboard :=
        public.get_project_dashboard(v_project);


    IF v_dashboard #>> '{summary,schedule_health}'
        IS DISTINCT FROM 'completed'

    OR (
        v_dashboard #>> '{summary,overall_progress}'
    )::numeric IS DISTINCT FROM 100

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Completed dashboard metrics';

    END IF;


    v_portfolio_after :=
        public.get_portfolio_dashboard();


    IF (
        v_portfolio_after #>> '{summary,completed}'
    )::bigint IS DISTINCT FROM (

        (
            v_portfolio_before #>> '{summary,completed}'
        )::bigint + 1

    ) THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Completed portfolio metrics';

    END IF;


    v_result :=
        public.get_deadline_notifications(100);


    IF EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_result -> 'notifications'
        ) n(value)

        WHERE n.value ->> 'project_id'
            = v_project::text

    ) THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Completed project reminder';

    END IF;


    RAISE NOTICE
        'TEST 09 PASS: Completion integration';


    -- TEST 10: Final baseline, custom field
    -- and Audit History integrity.

    IF NOT EXISTS (

        SELECT 1

        FROM public.projects

        WHERE id = v_project

          AND status = 'completed'

          AND planned_start_date = v_today - 30

          AND planned_completion_date = v_today + 5

          AND actual_completion_date = v_today

    ) THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Project baseline integrity';

    END IF;


    IF (
        SELECT count(*)
        FROM public.planned_baselines
        WHERE project_id = v_project
    ) IS DISTINCT FROM 4::bigint

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Baseline records missing';

    END IF;


    IF (
        SELECT count(*)
        FROM public.custom_field_values
        WHERE project_id = v_project
    ) IS DISTINCT FROM 3::bigint

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Required values missing';

    END IF;


    IF NOT EXISTS (

        SELECT 1

        FROM public.audit_logs

        WHERE project_id = v_project

          AND entity_type = 'project'

          AND after_data ->> 'status' = 'completed'

          AND reason =
                'Integration: complete project'

          AND performed_by = v_pm

    ) THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Completion Audit History';

    END IF;


    PERFORM
        private.enforce_project_required_custom_fields(
            v_project
        );


    SET CONSTRAINTS ALL IMMEDIATE;


    RAISE NOTICE
        'TEST 10 PASS: Final database integrity';


    RAISE NOTICE '========================================';

    RAISE NOTICE
        'ALL 10 BUSINESS LOGIC INTEGRATION CHECKS PASSED';

    RAISE NOTICE '========================================';

END;
$integration$;

ROLLBACK;
