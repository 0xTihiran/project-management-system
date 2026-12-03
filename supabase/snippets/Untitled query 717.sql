
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_pm2 uuid;
    v_tet uuid;

    v_project uuid;
    v_report_id uuid;
    v_second_report_id uuid;

    v_today date := private.application_today();

    v_eligibility jsonb;
    v_preview jsonb;
    v_report jsonb;
    v_result jsonb;

    v_audit public.audit_logs;

    v_blocked boolean;

BEGIN

    -- Resolve local test accounts.

    SELECT p.id INTO STRICT v_pm
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.is_active
      AND p.role = 'project_manager';

    SELECT p.id INTO STRICT v_pm2
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm2.test@example.com'
      AND p.is_active
      AND p.role = 'project_manager';

    SELECT p.id INTO STRICT v_tet
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'tet.test@example.com'
      AND p.is_active
      AND p.role = 'technical_evaluation_team';


    -- Authenticate as Project Manager.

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

    v_project := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code',
                    'REPORT-AUDIT-' ||
                    gen_random_uuid()::text,

                'name',
                    'Report Audit Verification',

                'status', 'in_progress',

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

                    'name', 'Implementation',

                    'status', 'completed',

                    'planned_completion_date',
                        v_today - 5,

                    'actual_completion_date',
                        v_today - 2

                )

            )

        )

    );


    -- Complete the project.

    v_eligibility :=
        public.get_project_completion_eligibility(
            v_project
        );

    PERFORM public.complete_project(

        v_project,

        v_today,

        jsonb_build_object(

            'executive_summary',

            'Report Audit History verification.'

        ),

        v_eligibility ->> 'snapshot_token'

    );

    SET CONSTRAINTS ALL IMMEDIATE;


    -- TEST 01: Preview must not create an audit event.

    v_preview :=
        public.preview_completed_project_report(
            v_project
        );

    IF EXISTS (

        SELECT 1
        FROM public.audit_logs
        WHERE project_id = v_project
          AND action_type = 'report_generated'

    ) THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Preview created audit event';

    END IF;

    RAISE NOTICE
        'TEST 01 PASS: Nonpersistent preview';


    -- TEST 02: Generate report and automatic audit event.

    v_report :=
        public.generate_completed_project_report(

            v_project,

            v_preview ->> 'snapshot_token',

            'Initial audited report generation'

        );

    v_report_id :=
        (v_report ->> 'report_id')::uuid;


    SELECT a.*

    INTO STRICT v_audit

    FROM public.audit_logs a

    WHERE a.project_id = v_project

      AND a.entity_type = 'report'

      AND a.entity_id = v_report_id

      AND a.action_type = 'report_generated';


    IF v_audit.performed_by
        IS DISTINCT FROM v_pm

    OR v_audit.performed_by_role
        IS DISTINCT FROM 'project_manager'

    OR v_audit.reason
        IS DISTINCT FROM
            'Initial audited report generation'

    OR v_audit.before_data IS NOT NULL

    OR v_audit.after_data ->> 'report_reference'
        IS DISTINCT FROM
            v_report ->> 'report_reference'

    OR v_audit.after_data ->> 'content_hash'
        IS DISTINCT FROM
            v_report ->> 'content_hash'

    OR v_audit.after_data ? 'report_data'

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Report audit metadata';

    END IF;

    RAISE NOTICE
        'TEST 02 PASS: Automatic report generation audit';


    -- TEST 03: Report and audit linkage.

    IF (v_report ->> 'has_generation_audit')::boolean
        IS DISTINCT FROM true

    OR v_report ->> 'generation_audit_id'
        IS DISTINCT FROM v_audit.id::text

    OR (

        v_audit.original_planned_dates
            ->> 'planned_completion_date'

    )::date IS DISTINCT FROM v_today - 5

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Report audit linkage';

    END IF;


    v_result :=
        public.get_project_report_audit(
            v_report_id
        );

    IF (v_result ->> 'audit_integrity_valid')::boolean
        IS DISTINCT FROM true

    OR v_result #>> '{audit,audit_id}'
        IS DISTINCT FROM v_audit.id::text

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Audit retrieval';

    END IF;

    RAISE NOTICE
        'TEST 03 PASS: Report and audit traceability';


    -- TEST 04: Retrieval and verification create no
    -- additional generation events.

    PERFORM public.get_project_report(v_report_id);

    PERFORM public.verify_project_report(v_report_id);

    PERFORM public.list_project_reports(v_project);

    IF (

        SELECT count(*)

        FROM public.audit_logs

        WHERE project_id = v_project

          AND action_type = 'report_generated'

    ) IS DISTINCT FROM 1::bigint

    THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Duplicate audit event';

    END IF;

    RAISE NOTICE
        'TEST 04 PASS: Read-only operations';


    -- TEST 05: Independent report generation events.

    v_preview :=
        public.preview_completed_project_report(
            v_project
        );

    v_result :=
        public.generate_completed_project_report(

            v_project,

            v_preview ->> 'snapshot_token'

        );

    v_second_report_id :=
        (v_result ->> 'report_id')::uuid;


    IF v_second_report_id = v_report_id

    OR (

        SELECT count(*)

        FROM public.audit_logs

        WHERE project_id = v_project

          AND action_type = 'report_generated'

    ) IS DISTINCT FROM 2::bigint

    OR NOT EXISTS (

        SELECT 1

        FROM public.audit_logs

        WHERE entity_type = 'report'

          AND entity_id = v_second_report_id

          AND action_type = 'report_generated'

          AND reason =
              'Completed project report generated'

    )

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Independent report audits';

    END IF;


    v_result :=
        public.list_project_reports(v_project);

    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 2

    OR EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_result -> 'reports'
        ) r(value)

        WHERE (

            r.value ->> 'has_generation_audit'

        )::boolean IS DISTINCT FROM true

        OR r.value ->> 'generation_audit_id' IS NULL

        OR r.value ? 'report_data'

    )

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Report history audit links';

    END IF;

    RAISE NOTICE
        'TEST 05 PASS: Independent report history events';


    -- TEST 06: Report and audit transactional rollback.
    --
    -- Generate another report inside a subtransaction,
    -- then deliberately roll back that subtransaction.

    v_blocked := false;

    BEGIN

        PERFORM
            private.persist_completed_project_report(

                v_project,

                'Transactional rollback verification'

            );


        IF (

            SELECT count(*)

            FROM public.audit_logs

            WHERE project_id = v_project

              AND action_type = 'report_generated'

        ) IS DISTINCT FROM 3::bigint

        THEN

            RAISE EXCEPTION
                'TEST 06 FAIL: Audit not recorded';

        END IF;


        RAISE EXCEPTION
            USING
                ERRCODE = 'P9001',
                MESSAGE = 'Intentional test rollback';

    EXCEPTION

        WHEN SQLSTATE 'P9001' THEN
            v_blocked := true;

    END;


    IF NOT v_blocked

    OR (

        SELECT count(*)
        FROM public.project_reports
        WHERE project_id = v_project

    ) IS DISTINCT FROM 2::bigint

    OR (

        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
          AND action_type = 'report_generated'

    ) IS DISTINCT FROM 2::bigint

    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Transactional rollback';

    END IF;

    RAISE NOTICE
        'TEST 06 PASS: Atomic report and audit rollback';


    -- TEST 07: Audit History immutability.

    v_blocked := false;

    BEGIN

        UPDATE public.audit_logs

        SET reason = 'Unauthorized audit modification'

        WHERE id = v_audit.id;

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Audit modification permitted';

    END IF;


    v_blocked := false;

    BEGIN

        DELETE FROM public.audit_logs

        WHERE id = v_audit.id;

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Audit deletion permitted';

    END IF;

    RAISE NOTICE
        'TEST 07 PASS: Audit History immutability';


    -- TEST 08: Assigned TET read-only access.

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


    v_result :=
        public.get_project_report_audit(
            v_report_id
        );

    IF (v_result ->> 'audit_integrity_valid')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: TET audit retrieval';

    END IF;


    v_blocked := false;

    BEGIN

        PERFORM
            private.persist_completed_project_report(

                v_project,

                'Unauthorized TET generation'

            );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: TET generation permitted';

    END IF;

    RAISE NOTICE
        'TEST 08 PASS: TET read-only reporting';


    -- TEST 09: Unauthorized project audit access.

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

        PERFORM public.get_project_report_audit(
            v_report_id
        );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Unauthorized audit retrieval';

    END IF;

    RAISE NOTICE
        'TEST 09 PASS: Cross-project access restriction';


    -- TEST 10: Final integrity and security.

    IF has_function_privilege(

        'authenticated',

        'public.get_project_report_audit(uuid)',

        'EXECUTE'

    )

    OR has_function_privilege(

        'anon',

        'public.get_project_report_audit(uuid)',

        'EXECUTE'

    )

    OR has_function_privilege(

        'authenticated',

        'private.audit_project_report_generation()',

        'EXECUTE'

    )

    OR private.verify_project_report_integrity(
        v_report_id
    ) IS DISTINCT FROM true

    OR private.verify_project_report_integrity(
        v_second_report_id
    ) IS DISTINCT FROM true

    OR (

        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
          AND action_type = 'report_generated'

    ) IS DISTINCT FROM 2::bigint

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Final security or integrity';

    END IF;

    RAISE NOTICE
        'TEST 10 PASS: Final integrity and security';


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 10 REPORT AUDIT INTEGRATION CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$test$;

ROLLBACK;
