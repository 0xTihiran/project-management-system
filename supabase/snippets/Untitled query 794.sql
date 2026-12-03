
BEGIN;

DO $test$
DECLARE
    v_pm uuid;
    v_tet uuid;
    v_pm2 uuid;

    v_project uuid;
    v_report_id uuid;
    v_second_report_id uuid;

    v_today date := private.application_today();
    v_updated_at timestamptz;

    v_eligibility jsonb;
    v_preview jsonb;
    v_new_preview jsonb;
    v_report jsonb;
    v_second_report jsonb;
    v_result jsonb;
    v_team jsonb;
    v_deletion jsonb;

    v_blocked boolean;

BEGIN

    -- Resolve existing local test accounts.

    SELECT p.id INTO STRICT v_pm
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.is_active
      AND p.role = 'project_manager';

    SELECT p.id INTO STRICT v_tet
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'tet.test@example.com'
      AND p.is_active
      AND p.role = 'technical_evaluation_team';

    SELECT p.id INTO STRICT v_pm2
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm2.test@example.com'
      AND p.is_active
      AND p.role = 'project_manager';


    -- Authenticate as primary Project Manager.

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


    -- Create temporary project.
    --
    -- Stage A: 2 days early.
    -- Stage B: 3 days delayed.
    -- Project: 5 days delayed.

    v_project := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code',
                    'REPORT-FINAL-' ||
                    gen_random_uuid()::text,

                'name',
                    'Final Reporting Integration',

                'status', 'in_progress',

                'priority', 'high',

                'planned_start_date',
                    v_today - 30,

                'actual_start_date',
                    v_today - 28,

                'planned_completion_date',
                    v_today - 5

            ),

            'team_members', jsonb_build_array(

                jsonb_build_object(
                    'user_id', v_tet
                )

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

                    'status', 'completed',

                    'planned_completion_date',
                        v_today - 5,

                    'actual_completion_date',
                        v_today - 2

                )

            )

        )

    );


    -- TEST 01: Completed-only report eligibility.

    v_result :=
        public.get_project_report_eligibility(
            v_project
        );

    IF (v_result ->> 'is_eligible')::boolean
        IS DISTINCT FROM false

    OR (v_result ->> 'can_generate')::boolean
        IS DISTINCT FROM false

    THEN
        RAISE EXCEPTION
            'TEST 01 FAIL: Incomplete project eligibility';
    END IF;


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
                'Original final project summary.',

            'achievements',
                'All planned deliverables completed.',

            'lessons_learned',
                'Improve schedule coordination.'

        ),

        v_eligibility ->> 'snapshot_token'

    );

    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;


    v_result :=
        public.get_project_report_eligibility(
            v_project
        );

    IF (v_result ->> 'can_generate')::boolean
        IS DISTINCT FROM true

    THEN
        RAISE EXCEPTION
            'TEST 01 FAIL: Completed project eligibility';
    END IF;

    RAISE NOTICE
        'TEST 01 PASS: Completion and report eligibility';


    -- TEST 02: Report aggregation, variance and graphs.

    v_preview :=
        public.preview_completed_project_report(
            v_project
        );

    IF (

        v_preview #>>
            '{report_data,summary,overall_progress}'

    )::numeric IS DISTINCT FROM 100

    OR (

        v_preview #>>
            '{report_data,summary,completion_variance_days}'

    )::integer IS DISTINCT FROM 5

    OR jsonb_array_length(

        v_preview #>
            '{report_data,graphs,stage_completion_dates,data}'

    ) IS DISTINCT FROM 2

    OR (

        v_preview #>>
            '{report_data,graphs,stage_variance,data,0,variance_days}'

    )::integer IS DISTINCT FROM -2

    OR (

        v_preview #>>
            '{report_data,graphs,stage_variance,data,1,variance_days}'

    )::integer IS DISTINCT FROM 3

    THEN
        RAISE EXCEPTION
            'TEST 02 FAIL: Report datasets';
    END IF;

    RAISE NOTICE
        'TEST 02 PASS: Report aggregation and variance';


    -- TEST 03: Permanent report and automatic audit.

    v_report :=
        public.generate_completed_project_report(

            v_project,

            v_preview ->> 'snapshot_token',

            'Final integration report'

        );

    v_report_id :=
        (v_report ->> 'report_id')::uuid;

    IF v_report_id IS NULL

    OR (v_report ->> 'integrity_verified')::boolean
        IS DISTINCT FROM true

    OR (v_report ->> 'has_generation_audit')::boolean
        IS DISTINCT FROM true

    OR v_report ->> 'generation_audit_id' IS NULL

    THEN
        RAISE EXCEPTION
            'TEST 03 FAIL: Report persistence or audit';
    END IF;

    RAISE NOTICE
        'TEST 03 PASS: Permanent report and automatic audit';


    -- TEST 04: Authorized correction and stale preview.

    SELECT updated_at
    INTO STRICT v_updated_at
    FROM public.project_closure_details
    WHERE project_id = v_project;

    PERFORM public.update_project_closure_details(

        v_project,

        jsonb_build_object(
            'executive_summary',
            'Corrected final project summary.'
        ),

        v_updated_at,

        'Final integration: closure correction'

    );

    v_blocked := false;

    BEGIN

        PERFORM public.generate_completed_project_report(

            v_project,

            v_preview ->> 'snapshot_token',

            'Stale preview attempt'

        );

    EXCEPTION
        WHEN SQLSTATE '40001' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 04 FAIL: Stale preview accepted';
    END IF;

    RAISE NOTICE
        'TEST 04 PASS: Stale preview protection';


    -- TEST 05: Independent historical snapshots.

    v_new_preview :=
        public.preview_completed_project_report(
            v_project
        );

    v_second_report :=
        public.generate_completed_project_report(

            v_project,

            v_new_preview ->> 'snapshot_token',

            'Report after authorized correction'

        );

    v_second_report_id :=
        (v_second_report ->> 'report_id')::uuid;

    v_result :=
        public.get_project_report(v_report_id);

    IF v_result #>>
        '{report_data,closure,executive_summary}'

        IS DISTINCT FROM
            'Original final project summary.'

    OR v_second_report #>>
        '{report_data,closure,executive_summary}'

        IS DISTINCT FROM
            'Corrected final project summary.'

    OR v_report_id = v_second_report_id

    OR v_report ->> 'content_hash'
        IS NOT DISTINCT FROM
            v_second_report ->> 'content_hash'

    THEN
        RAISE EXCEPTION
            'TEST 05 FAIL: Historical preservation';
    END IF;

    RAISE NOTICE
        'TEST 05 PASS: Independent historical snapshots';


    -- TEST 06: Report history and integrity.

    v_result :=
        public.list_project_reports(v_project);

    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 2

    OR EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_result -> 'reports'
        ) r(value)

        WHERE r.value ? 'report_data'

           OR (
               r.value ->> 'has_generation_audit'
           )::boolean IS DISTINCT FROM true

    )

    OR private.verify_project_report_integrity(
        v_report_id
    ) IS DISTINCT FROM true

    OR private.verify_project_report_integrity(
        v_second_report_id
    ) IS DISTINCT FROM true

    THEN
        RAISE EXCEPTION
            'TEST 06 FAIL: Report history or integrity';
    END IF;

    RAISE NOTICE
        'TEST 06 PASS: Report history and integrity';


    -- Switch to assigned TET.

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


    -- TEST 07: TET read-only report access.

    v_result :=
        public.get_project_report(v_report_id);

    IF v_result ->> 'report_id'
        IS DISTINCT FROM v_report_id::text

    THEN
        RAISE EXCEPTION
            'TEST 07 FAIL: TET report retrieval';
    END IF;

    v_result :=
        public.get_project_report_audit(
            v_report_id
        );

    IF (v_result ->> 'audit_integrity_valid')::boolean
        IS DISTINCT FROM true

    THEN
        RAISE EXCEPTION
            'TEST 07 FAIL: TET audit retrieval';
    END IF;

    v_blocked := false;

    BEGIN

        PERFORM public.generate_completed_project_report(

            v_project,

            v_new_preview ->> 'snapshot_token'

        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 07 FAIL: TET generated report';
    END IF;

    RAISE NOTICE
        'TEST 07 PASS: TET read-only reporting';


    -- TEST 08: Unauthorized Project Manager.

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

        PERFORM public.get_project_report(
            v_report_id
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 08 FAIL: Unauthorized report access';
    END IF;

    RAISE NOTICE
        'TEST 08 PASS: Cross-project access protection';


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


    -- TEST 09: Removed member access revocation.

    v_team :=
        public.get_project_team(v_project);

    PERFORM public.remove_project_member(

        v_project,

        v_tet,

        v_team ->> 'snapshot_token',

        'Final integration: membership removal'

    );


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

    v_blocked := false;

    BEGIN

        PERFORM public.get_project_report(
            v_report_id
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 09 FAIL: Removed member retained access';
    END IF;

    RAISE NOTICE
        'TEST 09 PASS: Removed member access revocation';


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


    -- TEST 10: Project deletion preserves reports
    -- and their Audit History.

    SELECT updated_at
    INTO STRICT v_updated_at
    FROM public.projects
    WHERE id = v_project;

    v_deletion :=
        public.preview_deletion(v_project, null);

    PERFORM public.delete_project(

        v_project,

        v_updated_at,

        'Final integration: project deletion',

        v_deletion ->> 'snapshot_token'

    );

    SET CONSTRAINTS ALL IMMEDIATE;


    IF (

        SELECT count(*)
        FROM public.project_reports
        WHERE project_id = v_project

    ) IS DISTINCT FROM 2::bigint

    OR (

        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
          AND entity_type = 'report'
          AND action_type = 'report_generated'

    ) IS DISTINCT FROM 2::bigint

    OR private.verify_project_report_integrity(
        v_report_id
    ) IS DISTINCT FROM true

    OR private.verify_project_report_integrity(
        v_second_report_id
    ) IS DISTINCT FROM true

    THEN
        RAISE EXCEPTION
            'TEST 10 FAIL: Historical report preservation';
    END IF;


    -- Ordinary RPC access must now be denied.

    v_blocked := false;

    BEGIN

        PERFORM public.get_project_report(
            v_report_id
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 10 FAIL: Deleted project report accessible';
    END IF;

    RAISE NOTICE
        'TEST 10 PASS: Deleted project report preservation';


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 10 REPORTING INTEGRATION CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$test$;

ROLLBACK;
