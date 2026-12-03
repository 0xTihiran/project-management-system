
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_project uuid;
    v_activity uuid;

    v_today date := private.application_today();

    v_eligibility jsonb;
    v_result jsonb;

    v_updated_at timestamptz;
    v_blocked boolean;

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


    -- Create a temporary eligible project.

    v_project := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code',
                    'REPORT-INTEGRITY-' ||
                    gen_random_uuid()::text,

                'name',
                    'Completed Report Integrity Verification',

                'status', 'in_progress',

                'planned_start_date', v_today - 30,

                'planned_completion_date', v_today - 5,

                'actual_start_date', v_today - 28

            ),

            'activities', jsonb_build_array(

                jsonb_build_object(

                    'name', 'Completed Stage',

                    'status', 'completed',

                    'progress', 100,

                    'planned_completion_date',
                        v_today - 7,

                    'actual_completion_date',
                        v_today - 3

                )

            )

        )

    );


    SELECT id
    INTO STRICT v_activity
    FROM public.activities
    WHERE project_id = v_project;


    v_eligibility :=
        public.get_project_completion_eligibility(
            v_project
        );


    PERFORM public.complete_project(

        v_project,

        v_today - 1,

        jsonb_build_object(
            'executive_summary',
            'Completed project integrity verification.'
        ),

        v_eligibility ->> 'snapshot_token'

    );


    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;


    RAISE NOTICE
        'TEST 01 PASS: Normal project completion';


    -- TEST 02: Valid actual-date correction.

    SELECT updated_at
    INTO STRICT v_updated_at
    FROM public.projects
    WHERE id = v_project;


    PERFORM public.update_project(

        v_project,

        jsonb_build_object(
            'actual_completion_date',
            v_today
        ),

        v_updated_at,

        'Integrity verification: valid date correction'

    );


    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;


    RAISE NOTICE
        'TEST 02 PASS: Valid actual-date correction';


    -- TEST 03: Invalid project completion date.

    v_blocked := false;

    BEGIN

        UPDATE public.projects

        SET actual_completion_date = v_today - 4

        WHERE id = v_project;


        SET CONSTRAINTS ALL IMMEDIATE;

    EXCEPTION

        WHEN SQLSTATE '23514'
          OR SQLSTATE '22023' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Invalid project date accepted';

    END IF;


    RAISE NOTICE
        'TEST 03 PASS: Invalid project date blocked';


    -- TEST 04: Reopening completed project prohibited.

    v_blocked := false;

    BEGIN

        UPDATE public.projects

        SET status = 'in_progress'

        WHERE id = v_project;

    EXCEPTION

        WHEN SQLSTATE '23514' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Completed project reopened';

    END IF;


    RAISE NOTICE
        'TEST 04 PASS: Completed project cannot reopen';


    -- TEST 05: Closure history protected.

    v_blocked := false;

    BEGIN

        DELETE FROM public.project_closure_details

        WHERE project_id = v_project;

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Closure history deleted';

    END IF;


    RAISE NOTICE
        'TEST 05 PASS: Closure history protected';


    -- TEST 06: Individual activity deletion blocked.

    v_blocked := false;

    BEGIN

        UPDATE public.activities

        SET

            is_deleted = true,

            deleted_at = clock_timestamp(),

            deleted_by = v_pm,

            deletion_reason =
                'Integrity verification attempt'

        WHERE id = v_activity;


        SET CONSTRAINTS ALL IMMEDIATE;

    EXCEPTION

        WHEN SQLSTATE '23514'
          OR SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Individual activity deleted';

    END IF;


    RAISE NOTICE
        'TEST 06 PASS: Completed activity protected';


    -- TEST 07: Full project deletion remains supported.

    SELECT updated_at
    INTO STRICT v_updated_at
    FROM public.projects
    WHERE id = v_project;


    v_result :=
        public.preview_deletion(
            v_project,
            null::uuid
        );


    PERFORM public.delete_project(

        v_project,

        v_updated_at,

        'Integrity verification: full project deletion',

        v_result ->> 'snapshot_token'

    );


    SET CONSTRAINTS ALL IMMEDIATE;


    IF NOT EXISTS (

        SELECT 1
        FROM public.projects

        WHERE id = v_project
          AND is_deleted = true

    ) THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Full project deletion failed';

    END IF;


    IF NOT EXISTS (

        SELECT 1
        FROM public.project_closure_details

        WHERE project_id = v_project

    ) THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Closure history not preserved';

    END IF;


    RAISE NOTICE
        'TEST 07 PASS: Cascading deletion compatible';


    RAISE NOTICE
        'ALL 7 COMPLETED PROJECT INTEGRITY CHECKS PASSED';

END;
$test$;

ROLLBACK;
