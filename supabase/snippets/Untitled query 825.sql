
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_tet uuid;

    v_project uuid;

    v_today date := private.application_today();

    v_eligibility jsonb;

    v_report_1 public.project_reports;
    v_report_2 public.project_reports;
    v_stored_report public.project_reports;

    v_blocked boolean;

BEGIN

    -- Resolve active test accounts.

    SELECT p.id INTO STRICT v_pm

    FROM public.profiles p

    JOIN auth.users u
        ON u.id = p.id

    WHERE u.email = 'pm.test@example.com'
      AND p.is_active = true
      AND p.role = 'project_manager';


    SELECT p.id INTO STRICT v_tet

    FROM public.profiles p

    JOIN auth.users u
        ON u.id = p.id

    WHERE u.email = 'tet.test@example.com'
      AND p.is_active = true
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

            'project',

            jsonb_build_object(

                'project_code',

                    'REPORT-SNAPSHOT-' ||
                    gen_random_uuid()::text,

                'name',
                    'Persistent Report Verification',

                'status',
                    'in_progress',

                'planned_start_date',
                    v_today - 30,

                'actual_start_date',
                    v_today - 28,

                'planned_completion_date',
                    v_today - 5

            ),

            'team_members',

            jsonb_build_array(

                jsonb_build_object(
                    'user_id', v_tet
                )

            ),

            'activities',

            jsonb_build_array(

                jsonb_build_object(

                    'name',
                        'Implementation Stage',

                    'status',
                        'completed',

                    'planned_completion_date',
                        v_today - 5,

                    'actual_completion_date',
                        v_today - 2

                )

            )

        )

    );


    -- TEST 01: Incomplete project report restriction.

    v_blocked := false;

    BEGIN

        PERFORM
            private.persist_completed_project_report(
                v_project,
                'Incomplete report attempt'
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
        'TEST 01 PASS: Completed-only persistence';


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

            'Persistent report snapshot verification.'

        ),

        v_eligibility ->> 'snapshot_token'

    );


    SET CONSTRAINTS ALL IMMEDIATE;


    -- TEST 02: Generate first permanent snapshot.

    v_report_1 :=

        private.persist_completed_project_report(

            v_project,

            'Initial report generation'

        );


    IF v_report_1.id IS NULL

    OR v_report_1.project_id
        IS DISTINCT FROM v_project

    OR v_report_1.report_reference
        !~ '^RPT-[0-9]{8}-[0-9]{12}$'

    OR v_report_1.generated_by
        IS DISTINCT FROM v_pm

    OR v_report_1.generated_by_role
        IS DISTINCT FROM 'project_manager'

    OR v_report_1.report_title
        IS DISTINCT FROM 'Completed Project Report'

    OR v_report_1.generation_reason
        IS DISTINCT FROM 'Initial report generation'

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Report metadata';

    END IF;


    RAISE NOTICE
        'TEST 02 PASS: Report creation and metadata';


    -- TEST 03: Complete report content.

    IF v_report_1.report_data #>> '{project,name}'

        IS DISTINCT FROM
            'Persistent Report Verification'

    OR (

        v_report_1.report_data #>>
            '{summary,overall_progress}'

    )::numeric IS DISTINCT FROM 100

    OR (

        v_report_1.report_data #>>
            '{summary,completion_variance_days}'

    )::integer IS DISTINCT FROM 5

    OR jsonb_array_length(

        v_report_1.report_data #>
            '{graphs,stage_completion_dates,data}'

    ) IS DISTINCT FROM 1

    OR v_report_1.report_data #>>
        '{generation,report_reference}'

        IS DISTINCT FROM
            v_report_1.report_reference

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Complete report content';

    END IF;


    RAISE NOTICE
        'TEST 03 PASS: Complete report payload';


    -- TEST 04: SHA-256 integrity and size.

    IF private.verify_project_report_integrity(
        v_report_1.id
    ) IS DISTINCT FROM true

    OR length(v_report_1.content_hash)
        IS DISTINCT FROM 64

    OR v_report_1.content_size_bytes <= 0

    OR private.calculate_report_content_hash(

        v_report_1.report_data

        || jsonb_build_object(
            'tampered',
            true
        )

    ) = v_report_1.content_hash

    THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Report integrity';

    END IF;


    RAISE NOTICE
        'TEST 04 PASS: SHA-256 integrity and size';


    -- TEST 05: Generate independent second snapshot.

    v_report_2 :=

        private.persist_completed_project_report(

            v_project,

            'Subsequent report generation'

        );


    IF v_report_2.id = v_report_1.id

    OR v_report_2.report_reference
        = v_report_1.report_reference

    OR v_report_2.content_hash
        = v_report_1.content_hash

    OR private.verify_project_report_integrity(
        v_report_2.id
    ) IS DISTINCT FROM true

    OR (

        SELECT count(*)

        FROM public.project_reports

        WHERE project_id = v_project

    ) IS DISTINCT FROM 2::bigint

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Independent snapshots';

    END IF;


    SELECT *

    INTO STRICT v_stored_report

    FROM public.project_reports

    WHERE id = v_report_1.id;


    IF v_stored_report.report_data

        IS DISTINCT FROM
            v_report_1.report_data

    OR v_stored_report.content_hash

        IS DISTINCT FROM
            v_report_1.content_hash

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Original snapshot changed';

    END IF;


    RAISE NOTICE
        'TEST 05 PASS: Independent permanent snapshots';


    -- TEST 06: UPDATE protection.

    v_blocked := false;

    BEGIN

        UPDATE public.project_reports

        SET report_title = 'Unauthorized modification'

        WHERE id = v_report_1.id;

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Report update permitted';

    END IF;


    RAISE NOTICE
        'TEST 06 PASS: Immutable report content';


    -- TEST 07: DELETE protection.

    v_blocked := false;

    BEGIN

        DELETE FROM public.project_reports

        WHERE id = v_report_1.id;

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Report deletion permitted';

    END IF;


    RAISE NOTICE
        'TEST 07 PASS: Report deletion protection';


    -- TEST 08: Assigned TET cannot generate snapshots.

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
        'TEST 08 PASS: Project Manager-only generation';


    -- Restore Project Manager identity.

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


    -- TEST 09: Security and truncate protection metadata.

    IF NOT EXISTS (

        SELECT 1

        FROM pg_class c

        JOIN pg_namespace n
            ON n.oid = c.relnamespace

        WHERE n.nspname = 'public'

          AND c.relname = 'project_reports'

          AND c.relrowsecurity = true

    )

    OR NOT EXISTS (

        SELECT 1

        FROM pg_trigger t

        WHERE t.tgrelid =
            'public.project_reports'::regclass

          AND t.tgname =
            'trg_10_protect_project_report_truncate'

          AND t.tgenabled = 'O'

          AND NOT t.tgisinternal

    )

    OR has_table_privilege(

        'authenticated',

        'public.project_reports',

        'SELECT, INSERT, UPDATE, DELETE, TRUNCATE'

    )

    OR has_table_privilege(

        'anon',

        'public.project_reports',

        'SELECT, INSERT, UPDATE, DELETE, TRUNCATE'

    )

    OR has_function_privilege(

        'authenticated',

        'private.persist_completed_project_report(uuid,text)',

        'EXECUTE'

    )

    OR has_function_privilege(

        'anon',

        'private.persist_completed_project_report(uuid,text)',

        'EXECUTE'

    )

    OR has_sequence_privilege(

        'authenticated',

        'private.project_report_reference_seq',

        'USAGE, SELECT, UPDATE'

    )

    OR has_sequence_privilege(

        'anon',

        'private.project_report_reference_seq',

        'USAGE, SELECT, UPDATE'

    )

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Report security';

    END IF;


    RAISE NOTICE
        'TEST 09 PASS: RLS and internal access restrictions';


    -- Final snapshot consistency.

    IF (

        SELECT count(*)

        FROM public.project_reports

        WHERE project_id = v_project

    ) IS DISTINCT FROM 2::bigint

    OR private.verify_project_report_integrity(
        v_report_1.id
    ) IS DISTINCT FROM true

    OR private.verify_project_report_integrity(
        v_report_2.id
    ) IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'Final report integrity verification failed';

    END IF;


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 9 PERSISTENT REPORT SNAPSHOT CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$test$;

ROLLBACK;
