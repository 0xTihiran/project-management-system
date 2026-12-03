
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_pm2 uuid;
    v_tet uuid;

    v_project uuid;
    v_report_id uuid;

    v_today date := private.application_today();

    v_eligibility jsonb;
    v_preview jsonb;
    v_new_preview jsonb;
    v_report jsonb;
    v_second_report jsonb;
    v_result jsonb;
    v_closure jsonb;

    v_blocked boolean;

BEGIN

    -- Resolve local test accounts.

    SELECT p.id INTO STRICT v_pm
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.is_active = true
      AND p.role = 'project_manager';

    SELECT p.id INTO STRICT v_pm2
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm2.test@example.com'
      AND p.is_active = true
      AND p.role = 'project_manager';

    SELECT p.id INTO STRICT v_tet
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'tet.test@example.com'
      AND p.is_active = true
      AND p.role = 'technical_evaluation_team';


    -- Authenticate as the primary PM.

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
                    'REPORT-RPC-' ||
                    gen_random_uuid()::text,

                'name',
                    'Secure Report RPC Verification',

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


    -- TEST 01: Incomplete project eligibility.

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


    v_blocked := false;

    BEGIN

        PERFORM public.preview_completed_project_report(
            v_project
        );

    EXCEPTION

        WHEN SQLSTATE '22023' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Incomplete project preview';

    END IF;

    RAISE NOTICE
        'TEST 01 PASS: Completed-only report access';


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
                'Original closure summary.'

        ),

        v_eligibility ->> 'snapshot_token'

    );

    SET CONSTRAINTS ALL IMMEDIATE;


    -- TEST 02: Completed project eligibility.

    v_result :=
        public.get_project_report_eligibility(
            v_project
        );

    IF (v_result ->> 'is_eligible')::boolean
        IS DISTINCT FROM true

    OR (v_result ->> 'can_generate')::boolean
        IS DISTINCT FROM true

    OR (v_result ->> 'report_count')::integer
        IS DISTINCT FROM 0

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Completed project eligibility';

    END IF;

    RAISE NOTICE
        'TEST 02 PASS: Completed project eligibility';


    -- TEST 03: Nonpersistent preview.

    v_preview :=
        public.preview_completed_project_report(
            v_project
        );

    IF (v_preview ->> 'is_preview')::boolean
        IS DISTINCT FROM true

    OR (v_preview ->> 'is_persisted')::boolean
        IS DISTINCT FROM false

    OR coalesce(
        v_preview ->> 'snapshot_token',
        ''
    ) !~ '^[0-9a-f]{64}$'

    OR EXISTS (

        SELECT 1
        FROM public.project_reports
        WHERE project_id = v_project

    )

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Report preview';

    END IF;

    RAISE NOTICE
        'TEST 03 PASS: Nonpersistent report preview';


    -- TEST 04: Permanent report generation.

    v_report :=
        public.generate_completed_project_report(

            v_project,

            v_preview ->> 'snapshot_token',

            'Initial secure report generation'

        );

    v_report_id :=
        (v_report ->> 'report_id')::uuid;

    IF v_report_id IS NULL

    OR (v_report ->> 'generated')::boolean
        IS DISTINCT FROM true

    OR (v_report ->> 'integrity_verified')::boolean
        IS DISTINCT FROM true

    OR v_report #>>
        '{report_data,closure,executive_summary}'

        IS DISTINCT FROM 'Original closure summary.'

    THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Permanent report generation';

    END IF;

    RAISE NOTICE
        'TEST 04 PASS: Permanent report generation';


    -- TEST 05: Retrieval and integrity verification.

    v_result :=
        public.get_project_report(v_report_id);

    IF v_result -> 'report_data'
        IS DISTINCT FROM v_report -> 'report_data'

    OR v_result ->> 'content_hash'
        IS DISTINCT FROM v_report ->> 'content_hash'

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Stored report retrieval';

    END IF;

    v_result :=
        public.verify_project_report(v_report_id);

    IF (v_result ->> 'integrity_valid')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Report integrity';

    END IF;

    RAISE NOTICE
        'TEST 05 PASS: Retrieval and integrity verification';


    -- Correct authorized closure information.

    SELECT to_jsonb(c)
    INTO STRICT v_closure
    FROM public.project_closure_details c
    WHERE c.project_id = v_project;

    PERFORM public.update_project_closure_details(

        v_project,

        jsonb_build_object(

            'executive_summary',
                'Corrected closure summary.'

        ),

        (v_closure ->> 'updated_at')::timestamptz,

        'Report verification: authorized correction'

    );


    -- TEST 06: Stale preview rejection.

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
            'TEST 06 FAIL: Stale preview accepted';

    END IF;

    IF (

        SELECT count(*)
        FROM public.project_reports
        WHERE project_id = v_project

    ) IS DISTINCT FROM 1::bigint

    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Stale report persisted';

    END IF;

    RAISE NOTICE
        'TEST 06 PASS: Stale preview protection';


    -- TEST 07: Historical snapshot preservation.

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

    v_result :=
        public.get_project_report(v_report_id);

    IF v_result #>>
        '{report_data,closure,executive_summary}'

        IS DISTINCT FROM 'Original closure summary.'

    OR v_second_report #>>
        '{report_data,closure,executive_summary}'

        IS DISTINCT FROM 'Corrected closure summary.'

    OR v_second_report ->> 'report_id'
        IS NOT DISTINCT FROM v_report_id::text

    THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Historical preservation';

    END IF;

    RAISE NOTICE
        'TEST 07 PASS: Historical snapshot preservation';


    -- TEST 08: Paginated report history.

    v_result :=
        public.list_project_reports(
            v_project,
            1,
            0
        );

    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 2

    OR (v_result ->> 'returned_count')::integer
        IS DISTINCT FROM 1

    OR (v_result ->> 'has_more')::boolean
        IS DISTINCT FROM true

    OR v_result #>> '{reports,0,report_id}'
        IS DISTINCT FROM
            v_second_report ->> 'report_id'

    OR (v_result #> '{reports,0}') ? 'report_data'

    THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: Report history first page';

    END IF;

    v_result :=
        public.list_project_reports(
            v_project,
            1,
            1
        );

    IF v_result #>> '{reports,0,report_id}'
        IS DISTINCT FROM v_report_id::text

    OR (v_result ->> 'has_more')::boolean
        IS DISTINCT FROM false

    THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: Report history second page';

    END IF;

    RAISE NOTICE
        'TEST 08 PASS: Paginated report history';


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


    -- TEST 09: TET read-only reporting.

    v_result :=
        public.get_project_report_eligibility(
            v_project
        );

    IF (v_result ->> 'can_generate')::boolean
        IS DISTINCT FROM false

    OR (v_result ->> 'can_preview')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: TET permissions';

    END IF;

    v_result :=
        public.preview_completed_project_report(
            v_project
        );

    IF v_result ->> 'snapshot_token' IS NOT NULL THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: TET mutation token exposed';

    END IF;

    v_result :=
        public.get_project_report(v_report_id);

    IF v_result ->> 'report_id'
        IS DISTINCT FROM v_report_id::text

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: TET retrieval';

    END IF;

    v_result :=
        public.list_project_reports(v_project);

    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 2

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: TET history';

    END IF;

    v_blocked := false;

    BEGIN

        PERFORM public.generate_completed_project_report(

            v_project,

            v_new_preview ->> 'snapshot_token',

            'Unauthorized TET generation'

        );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: TET generated report';

    END IF;

    RAISE NOTICE
        'TEST 09 PASS: TET read-only reporting';


    -- Switch to unauthorized PM.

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


    -- TEST 10: Cross-project access restrictions.

    v_blocked := false;

    BEGIN

        PERFORM public.get_project_report(v_report_id);

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Unauthorized report retrieval';

    END IF;

    v_blocked := false;

    BEGIN

        PERFORM public.list_project_reports(v_project);

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Unauthorized report history';

    END IF;

    v_blocked := false;

    BEGIN

        PERFORM public.preview_completed_project_report(
            v_project
        );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Unauthorized report preview';

    END IF;

    v_blocked := false;

    BEGIN

        PERFORM public.verify_project_report(v_report_id);

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Unauthorized integrity verification';

    END IF;

    RAISE NOTICE
        'TEST 10 PASS: Cross-project access restrictions';


    -- TEST 11: RPC execution grants remain restricted.

    IF EXISTS (

        SELECT 1

        FROM unnest(ARRAY[

            'public.get_project_report_eligibility(uuid)',

            'public.preview_completed_project_report(uuid)',

            'public.generate_completed_project_report(uuid,text,text)',

            'public.get_project_report(uuid)',

            'public.list_project_reports(uuid,integer,integer)',

            'public.verify_project_report(uuid)'

        ]) f(signature)

        WHERE has_function_privilege(

            'authenticated',

            f.signature,

            'EXECUTE'

        )

        OR has_function_privilege(

            'anon',

            f.signature,

            'EXECUTE'

        )

    )

    THEN

        RAISE EXCEPTION
            'TEST 11 FAIL: Premature RPC execution grants';

    END IF;

    RAISE NOTICE
        'TEST 11 PASS: RPC execution restrictions';


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 11 SECURE REPORT RPC CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$test$;

ROLLBACK;
