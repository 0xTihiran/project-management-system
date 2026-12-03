
BEGIN;


-- ============================================================
-- Prepare test identities.
-- ============================================================

DO $setup$
DECLARE

    v_pm uuid;
    v_pm2 uuid;
    v_tet uuid;
    v_inactive uuid;

BEGIN

    SELECT id INTO STRICT v_pm

    FROM auth.users

    WHERE email = 'pm.test@example.com';


    SELECT id INTO STRICT v_pm2

    FROM auth.users

    WHERE email = 'pm2.test@example.com';


    SELECT id INTO STRICT v_tet

    FROM auth.users

    WHERE email = 'tet.test@example.com';


    SELECT id INTO STRICT v_inactive

    FROM auth.users

    WHERE email = 'tet.inactive@example.com';


    PERFORM set_config(
        'pms.test_pm', v_pm::text, true
    );

    PERFORM set_config(
        'pms.test_pm2', v_pm2::text, true
    );

    PERFORM set_config(
        'pms.test_tet', v_tet::text, true
    );

    PERFORM set_config(
        'pms.test_inactive', v_inactive::text, true
    );

    PERFORM set_config(
        'pms.test_today',
        private.application_today()::text,
        true
    );

END;
$setup$;


-- Execute application operations using the actual
-- authenticated PostgreSQL role.

SET LOCAL ROLE authenticated;


DO $test$
DECLARE

    v_pm uuid :=
        current_setting('pms.test_pm')::uuid;

    v_pm2 uuid :=
        current_setting('pms.test_pm2')::uuid;

    v_tet uuid :=
        current_setting('pms.test_tet')::uuid;

    v_inactive uuid :=
        current_setting('pms.test_inactive')::uuid;

    v_today date :=
        current_setting('pms.test_today')::date;

    v_project_id uuid;

    v_stage_id uuid;

    v_extra_ids uuid[];

    v_extra_id uuid;

    v_report_id uuid;

    v_project public.projects;

    v_activity public.activities;

    v_result jsonb;

    v_preview jsonb;

    v_token text;

    v_updated_at timestamptz;

    v_blocked boolean;

BEGIN

    IF current_user <> 'authenticated' THEN

        RAISE EXCEPTION
            'Authenticated database role required';

    END IF;


    -- Authenticate as primary Project Manager.

    PERFORM set_config(
        'request.jwt.claim.sub', v_pm::text, true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_pm,
            'role', 'authenticated'
        )::text,
        true
    );


    -- ========================================================
    -- TEST 01: Authorized project creation
    -- ========================================================

    v_project_id := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code',

                    'AUTH-' || gen_random_uuid()::text,

                'name',

                    'Controlled Mutation Verification',

                'status', 'in_progress',

                'planned_start_date', v_today - 30,

                'planned_completion_date', v_today - 5,

                'actual_start_date', v_today - 28

            ),

            'team_members', jsonb_build_array(

                jsonb_build_object(

                    'user_id', v_tet

                )

            ),

            'activities', jsonb_build_array(

                jsonb_build_object(

                    'name', 'Main Stage',

                    'status', 'in_progress',

                    'progress', 40,

                    'planned_completion_date',
                        v_today - 5

                )

            )

        )

    );


    v_result :=
        public.get_project_details(v_project_id);


    IF v_result #>> '{project,id}'
        IS DISTINCT FROM v_project_id::text

    OR (v_result ->> 'can_manage_project')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Project creation';

    END IF;


    RAISE NOTICE
        'TEST 01 PASS: Authorized project creation';


    -- ========================================================
    -- TEST 02: Project modification
    -- ========================================================

    v_updated_at := (

        v_result #>> '{project,updated_at}'

    )::timestamptz;


    v_project := public.update_project(

        v_project_id,

        jsonb_build_object(

            'name', 'Authorized Updated Project',

            'description',
                'Updated through authenticated RPC'

        ),

        v_updated_at,

        'Authorization verification'

    );


    IF v_project.name
        IS DISTINCT FROM 'Authorized Updated Project'

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Project modification';

    END IF;


    RAISE NOTICE
        'TEST 02 PASS: Authorized project modification';


    -- ========================================================
    -- TEST 03: Activity creation and modification
    -- ========================================================

    v_result :=
        public.get_project_activities(v_project_id);


    v_stage_id := (

        v_result #>> '{activities,0,activity_id}'

    )::uuid;


    v_extra_ids := public.create_activities(

        v_project_id,

        NULL,

        jsonb_build_array(

            jsonb_build_object(

                'name', 'Temporary Additional Stage',

                'planned_completion_date',
                    v_today - 3

            )

        ),

        'Authorization verification'

    );


    IF cardinality(v_extra_ids)
        IS DISTINCT FROM 1

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Activity creation';

    END IF;


    v_extra_id := v_extra_ids[1];


    v_result := public.get_activity_details(

        v_project_id,

        v_stage_id

    );


    v_activity := public.update_activity(

        v_project_id,

        v_stage_id,

        jsonb_build_object(

            'progress', 75

        ),

        (

            v_result #>> '{activity,updated_at}'

        )::timestamptz,

        'Authorization verification'

    );


    IF v_activity.progress
        IS DISTINCT FROM 75

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Activity modification';

    END IF;


    RAISE NOTICE
        'TEST 03 PASS: Activity creation and modification';


    -- ========================================================
    -- TEST 04: Locked planned date protection
    -- ========================================================

    v_blocked := false;


    BEGIN

        PERFORM public.update_project(

            v_project_id,

            jsonb_build_object(

                'planned_completion_date',
                    v_today + 30

            ),

            v_project.updated_at,

            'Unauthorized baseline change'

        );

    EXCEPTION

        WHEN SQLSTATE '23514' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Project baseline modification';

    END IF;


    v_blocked := false;


    BEGIN

        PERFORM public.update_activity(

            v_project_id,

            v_stage_id,

            jsonb_build_object(

                'planned_completion_date',
                    v_today + 30

            ),

            v_activity.updated_at,

            'Unauthorized baseline change'

        );

    EXCEPTION

        WHEN SQLSTATE '23514' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Activity baseline modification';

    END IF;


    RAISE NOTICE
        'TEST 04 PASS: Locked planned date protection';


    -- ========================================================
    -- TEST 05: Snapshot-protected activity deletion
    -- ========================================================

    v_result := public.get_activity_details(

        v_project_id,

        v_extra_id

    );


    v_preview := public.preview_deletion(

        v_project_id,

        v_extra_id

    );


    PERFORM public.delete_activity(

        v_project_id,

        v_extra_id,

        (

            v_result #>> '{activity,updated_at}'

        )::timestamptz,

        'Authorization verification: temporary stage',

        v_preview ->> 'snapshot_token'

    );


    v_result :=
        public.get_project_activities(v_project_id);


    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Activity deletion';

    END IF;


    RAISE NOTICE
        'TEST 05 PASS: Snapshot-protected activity deletion';


    -- ========================================================
    -- TEST 06: TET project mutation restrictions
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub', v_tet::text, true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_tet,
            'role', 'authenticated'
        )::text,
        true
    );


    -- TET can still retrieve assigned project information.

    v_result :=
        public.get_project_details(v_project_id);


    IF (v_result ->> 'can_manage_project')::boolean
        IS DISTINCT FROM false

    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: TET management capability';

    END IF;


    v_blocked := false;


    BEGIN

        PERFORM public.update_project(

            v_project_id,

            jsonb_build_object(

                'name', 'Unauthorized TET update'

            ),

            (

                v_result #>> '{project,updated_at}'

            )::timestamptz,

            'Unauthorized modification'

        );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: TET project modification';

    END IF;


    v_blocked := false;


    BEGIN

        PERFORM public.create_activities(

            v_project_id,

            NULL,

            '[]'::jsonb,

            'Unauthorized activity creation'

        );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: TET activity creation';

    END IF;


    v_blocked := false;


    BEGIN

        PERFORM public.preview_deletion(

            v_project_id,

            v_stage_id

        );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: TET deletion preview';

    END IF;


    v_blocked := false;


    BEGIN

        PERFORM public.create_project('{}'::jsonb);

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: TET project creation';

    END IF;


    RAISE NOTICE
        'TEST 06 PASS: TET project mutation restrictions';


    -- ========================================================
    -- TEST 07: Independent PM mutation isolation
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub', v_pm2::text, true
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

        PERFORM public.update_project(

            v_project_id,

            jsonb_build_object(

                'name', 'Unauthorized independent PM'

            ),

            v_project.updated_at,

            'Unauthorized modification'

        );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Independent PM mutation';

    END IF;


    RAISE NOTICE
        'TEST 07 PASS: Independent PM mutation isolation';


    -- ========================================================
    -- TEST 08: Inactive account mutation restrictions
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub', v_inactive::text, true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_inactive,
            'role', 'authenticated'
        )::text,
        true
    );


    v_blocked := false;


    BEGIN

        PERFORM public.create_project('{}'::jsonb);

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: Inactive account mutation';

    END IF;


    RAISE NOTICE
        'TEST 08 PASS: Inactive account protection';


    -- Restore authorized PM identity.

    PERFORM set_config(
        'request.jwt.claim.sub', v_pm::text, true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_pm,
            'role', 'authenticated'
        )::text,
        true
    );


    -- ========================================================
    -- TEST 09: Authorized project completion
    -- ========================================================

    v_result := public.get_activity_details(

        v_project_id,

        v_stage_id

    );


    v_activity := public.update_activity(

        v_project_id,

        v_stage_id,

        jsonb_build_object(

            'status', 'completed',

            'actual_completion_date', v_today - 1

        ),

        (

            v_result #>> '{activity,updated_at}'

        )::timestamptz,

        'Complete verification stage'

    );


    v_result :=

        public.get_project_completion_eligibility(

            v_project_id

        );


    IF (v_result ->> 'can_complete')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Completion eligibility: %',
            v_result;

    END IF;


    v_result := public.complete_project(

        v_project_id,

        v_today,

        jsonb_build_object(

            'executive_summary',

            'Project completed through authenticated RPC'

        ),

        v_result ->> 'snapshot_token',

        'Authorization verification'

    );


    IF (v_result ->> 'completed')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Project completion';

    END IF;


    RAISE NOTICE
        'TEST 09 PASS: Authorized project completion';


    -- ========================================================
    -- TEST 10: Permanent report generation
    -- ========================================================

    v_preview :=

        public.preview_completed_project_report(

            v_project_id

        );


    v_token := v_preview ->> 'snapshot_token';


    v_result := public.generate_completed_project_report(

        v_project_id,

        v_token,

        'Authorization verification report'

    );


    v_report_id := (

        v_result ->> 'report_id'

    )::uuid;


    IF v_report_id IS NULL

    OR (v_result ->> 'integrity_verified')::boolean
        IS DISTINCT FROM true

    OR (v_result ->> 'has_generation_audit')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Report generation';

    END IF;


    RAISE NOTICE
        'TEST 10 PASS: Permanent audited report generation';


    -- ========================================================
    -- TEST 11: TET report read and generation restrictions
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub', v_tet::text, true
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
        public.get_project_report(v_report_id);


    IF v_result ->> 'report_id'
        IS DISTINCT FROM v_report_id::text

    THEN

        RAISE EXCEPTION
            'TEST 11 FAIL: TET report retrieval';

    END IF;


    v_blocked := false;


    BEGIN

        PERFORM public.generate_completed_project_report(

            v_project_id,

            v_token,

            'Unauthorized TET report generation'

        );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 11 FAIL: TET report generation';

    END IF;


    RAISE NOTICE
        'TEST 11 PASS: TET report authorization';


    -- ========================================================
    -- TEST 12: Direct table and legacy RPC restrictions
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub', v_pm::text, true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_pm,
            'role', 'authenticated'
        )::text,
        true
    );


    v_blocked := false;


    BEGIN

        UPDATE public.projects

        SET name = 'Unauthorized direct mutation'

        WHERE id = v_project_id;

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 12 FAIL: Direct table mutation';

    END IF;


    IF EXISTS (

        SELECT 1

        FROM pg_proc p

        JOIN pg_namespace n

            ON n.oid = p.pronamespace

        WHERE n.nspname = 'public'

          AND p.proname IN (

              'delete_project',

              'delete_activity'

          )

          AND p.oid NOT IN (

              'public.delete_project(uuid,timestamptz,text,text)'
                  ::regprocedure,

              'public.delete_activity(uuid,uuid,timestamptz,text,text)'
                  ::regprocedure

          )

          AND has_function_privilege(

              current_user,

              p.oid,

              'EXECUTE'

          )

    ) THEN

        RAISE EXCEPTION
            'TEST 12 FAIL: Legacy deletion RPC access';

    END IF;


    RAISE NOTICE
        'TEST 12 PASS: Direct table and legacy RPC restrictions';


    -- ========================================================
    -- TEST 13: Controlled project deletion
    -- ========================================================

    v_result :=
        public.get_project_details(v_project_id);


    v_preview :=

        public.preview_deletion(

            v_project_id,

            NULL

        );


    PERFORM public.delete_project(

        v_project_id,

        (

            v_result #>> '{project,updated_at}'

        )::timestamptz,

        'Authorization verification: project deletion',

        v_preview ->> 'snapshot_token'

    );


    v_blocked := false;


    BEGIN

        PERFORM public.get_project_details(

            v_project_id

        );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 13 FAIL: Deleted project visibility';

    END IF;


    PERFORM set_config(

        'pms.test_project_id',

        v_project_id::text,

        true

    );


    PERFORM set_config(

        'pms.test_report_id',

        v_report_id::text,

        true

    );


    RAISE NOTICE
        'TEST 13 PASS: Controlled project deletion';

END;
$test$;


RESET ROLE;


-- Execute all pending deferred integrity checks.

SET CONSTRAINTS ALL IMMEDIATE;


-- ============================================================
-- TEST 14: Preserved historical records and final permissions
-- ============================================================

DO $final$
DECLARE

    v_project_id uuid :=

        current_setting('pms.test_project_id')::uuid;

    v_report_id uuid :=

        current_setting('pms.test_report_id')::uuid;

    v_rpc_count integer;

BEGIN

    -- Project must be soft deleted, not physically removed.

    IF NOT EXISTS (

        SELECT 1

        FROM public.projects

        WHERE id = v_project_id

          AND is_deleted

    ) THEN

        RAISE EXCEPTION
            'TEST 14 FAIL: Project deletion integrity';

    END IF;


    -- Permanent report snapshot must remain preserved.

    IF NOT EXISTS (

        SELECT 1

        FROM public.project_reports

        WHERE id = v_report_id

          AND project_id = v_project_id

    )

    OR private.verify_project_report_integrity(

        v_report_id

    ) IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 14 FAIL: Report preservation';

    END IF;


    -- Generation audit must remain preserved.

    IF (

        SELECT count(*)

        FROM public.audit_logs

        WHERE project_id = v_project_id

          AND entity_id = v_report_id

          AND entity_type = 'report'

          AND action_type = 'report_generated'

    ) <> 1 THEN

        RAISE EXCEPTION
            'TEST 14 FAIL: Report audit preservation';

    END IF;


    -- Verify approved RPC count.

    SELECT count(*)

    INTO v_rpc_count

    FROM pg_proc p

    JOIN pg_namespace n

        ON n.oid = p.pronamespace

    WHERE n.nspname = 'public'

      AND p.prokind = 'f'

      AND p.prosecdef

      AND NOT EXISTS (

          SELECT 1

          FROM pg_depend d

          WHERE d.classid = 'pg_proc'::regclass

            AND d.objid = p.oid

            AND d.refclassid = 'pg_extension'::regclass

            AND d.deptype = 'e'

      )

      AND has_function_privilege(

          'authenticated',

          p.oid,

          'EXECUTE'

      );


    IF v_rpc_count <> 49 THEN

        RAISE EXCEPTION
            'TEST 14 FAIL: Expected 49 RPCs, found %',
            v_rpc_count;

    END IF;


    IF has_function_privilege(

        'anon',

        'public.create_project(jsonb)',

        'EXECUTE'

    )

    OR has_function_privilege(

        'anon',

        'public.generate_completed_project_report(uuid,text,text)',

        'EXECUTE'

    )

    OR has_function_privilege(

        'authenticated',

        'public.get_project_report_audit(uuid)',

        'EXECUTE'

    )

    OR has_schema_privilege(

        'authenticated',

        'private',

        'USAGE'

    )

    THEN

        RAISE EXCEPTION
            'TEST 14 FAIL: Final authorization boundary';

    END IF;


    RAISE NOTICE
        'TEST 14 PASS: Historical preservation and permissions';


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 14 CONTROLLED BUSINESS LOGIC RPC CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$final$;


ROLLBACK;
