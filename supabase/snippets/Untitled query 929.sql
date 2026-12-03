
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

    v_deleted_activity_id uuid;

    v_update_audit_id uuid;

    v_deletion_audit_id uuid;

    v_report_id uuid;

    v_project public.projects;

    v_activity public.activities;

    v_result jsonb;

    v_preview jsonb;

    v_detail jsonb;

    v_blocked boolean;

    v_search text :=
        'AUDIT-' || gen_random_uuid()::text;

BEGIN

    IF current_user <> 'authenticated' THEN

        RAISE EXCEPTION
            'Authenticated role required';

    END IF;


    -- Authenticate as original Project Manager.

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


    v_project_id := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code', v_search,

                'name', 'Audit History Verification',

                'status', 'in_progress',

                'planned_start_date', v_today - 30,

                'planned_completion_date', v_today - 5,

                'actual_start_date', v_today - 28

            ),

            'team_members', jsonb_build_array(

                jsonb_build_object('user_id', v_tet),

                jsonb_build_object('user_id', v_pm2)

            ),

            'activities', jsonb_build_array(

                jsonb_build_object(

                    'name', 'Main Stage',

                    'status', 'in_progress',

                    'progress', 50,

                    'planned_completion_date',
                        v_today - 5

                )

            )

        )

    );


    v_result :=
        public.get_project_details(v_project_id);


    v_project := public.update_project(

        v_project_id,

        jsonb_build_object(

            'name', 'Updated Audit History Project'

        ),

        (
            v_result #>> '{project,updated_at}'
        )::timestamptz,

        'Audit verification project rename'

    );


    -- ========================================================
    -- TEST 01: Project Audit History and search
    -- ========================================================

    v_result := public.list_audit_history(

        p_project_id => v_project_id,

        p_search => 'Audit verification project rename'

    );


    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Audit History search';

    END IF;


    v_update_audit_id := (

        v_result #>> '{entries,0,audit_id}'

    )::uuid;


    IF v_update_audit_id IS NULL

       OR (

           v_result #>> '{entries,0,performed_by}'

       ) IS DISTINCT FROM v_pm::text

       OR (

           v_result #>> '{entries,0,action_type}'

       ) IS DISTINCT FROM 'project_updated'

       OR (

           v_result -> 'entries' -> 0

       ) ? 'before_data'

    THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Audit summary response';

    END IF;


    RAISE NOTICE
        'TEST 01 PASS: Project Audit History and search';


    -- ========================================================
    -- TEST 02: Complete audit entry and field changes
    -- ========================================================

    v_detail :=
        public.get_audit_entry(v_update_audit_id);


    IF v_detail #>> '{before_data,name}'

        IS DISTINCT FROM 'Audit History Verification'

    OR v_detail #>> '{after_data,name}'

        IS DISTINCT FROM 'Updated Audit History Project'

    OR v_detail ->> 'reason'

        IS DISTINCT FROM
            'Audit verification project rename'

    OR NOT EXISTS (

        SELECT 1

        FROM jsonb_array_elements(

            v_detail -> 'field_changes'

        ) AS f(change)

        WHERE f.change ->> 'field' = 'name'

          AND f.change ->> 'before' =
              'Audit History Verification'

          AND f.change ->> 'after' =
              'Updated Audit History Project'

    )

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Audit field changes';

    END IF;


    RAISE NOTICE
        'TEST 02 PASS: Before and after values';


    -- ========================================================
    -- TEST 03: Filters and pagination
    -- ========================================================

    v_result := public.list_audit_history(

        p_project_id => v_project_id,

        p_entity_type => 'project',

        p_action_type => 'project_updated',

        p_performed_by => v_pm,

        p_limit => 1

    );


    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    OR (v_result ->> 'returned_count')::integer
        IS DISTINCT FROM 1

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Audit filters';

    END IF;


    v_result := public.list_audit_history(

        p_project_id => v_project_id,

        p_action_type => 'project_updated',

        p_limit => 1,

        p_offset => 1

    );


    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    OR jsonb_array_length(v_result -> 'entries')
        IS DISTINCT FROM 0

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Audit pagination';

    END IF;


    v_blocked := false;

    BEGIN

        PERFORM public.list_audit_history(

            p_limit => 101

        );

    EXCEPTION

        WHEN SQLSTATE '22023' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Invalid pagination accepted';

    END IF;


    RAISE NOTICE
        'TEST 03 PASS: Audit filters and pagination';


    -- ========================================================
    -- TEST 04: Deleted activity history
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

                'name', 'Deleted Verification Stage',

                'planned_completion_date',
                    v_today - 3

            )

        ),

        'Audit verification activity creation'

    );


    v_deleted_activity_id := v_extra_ids[1];


    v_result := public.get_activity_details(

        v_project_id,

        v_deleted_activity_id

    );


    v_preview := public.preview_deletion(

        v_project_id,

        v_deleted_activity_id

    );


    PERFORM public.delete_activity(

        v_project_id,

        v_deleted_activity_id,

        (
            v_result #>> '{activity,updated_at}'
        )::timestamptz,

        'Audit verification activity deletion',

        v_preview ->> 'snapshot_token'

    );


    v_result := public.list_audit_history(

        p_project_id => v_project_id,

        p_entity_type => 'activity',

        p_entity_id => v_deleted_activity_id,

        p_action_type => 'activity_deleted'

    );


    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Deleted activity audit';

    END IF;


    v_deletion_audit_id := (

        v_result #>> '{entries,0,audit_id}'

    )::uuid;


    v_detail :=
        public.get_audit_entry(v_deletion_audit_id);


    IF v_detail ->> 'reason'

        IS DISTINCT FROM
            'Audit verification activity deletion'

    OR v_detail #>> '{before_data,name}'

        IS DISTINCT FROM
            'Deleted Verification Stage'

    OR (

        v_detail #>> '{after_data,is_deleted}'

    )::boolean IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Deleted activity details';

    END IF;


    RAISE NOTICE
        'TEST 04 PASS: Deleted activity history';


    -- ========================================================
    -- TEST 05: Historical project discovery
    -- ========================================================

    v_result := public.list_audit_projects(

        p_search => v_search,

        p_visibility => 'active'

    );


    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    OR v_result #>> '{projects,0,project_id}'

        IS DISTINCT FROM v_project_id::text

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Historical project discovery';

    END IF;


    v_result :=
        public.get_audit_project_details(v_project_id);


    IF (v_result ->> 'is_read_only')::boolean
        IS DISTINCT FROM true

    OR (

        v_result #>>
            '{audit_statistics,activity_deletion_count}'

    )::integer IS DISTINCT FROM 1

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Historical project details';

    END IF;


    RAISE NOTICE
        'TEST 05 PASS: Historical project discovery';


    -- ========================================================
    -- TEST 06: Assigned TET historical read access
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


    v_detail :=
        public.get_audit_entry(v_deletion_audit_id);


    IF v_detail ->> 'audit_id'

        IS DISTINCT FROM v_deletion_audit_id::text

    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: TET historical access';

    END IF;


    PERFORM public.list_audit_history(

        p_project_id => v_project_id

    );


    PERFORM public.get_audit_project_details(

        v_project_id

    );


    RAISE NOTICE
        'TEST 06 PASS: Assigned TET historical access';


    -- ========================================================
    -- TEST 07: Assigned PM historical read access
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


    v_detail :=
        public.get_audit_entry(v_update_audit_id);


    IF v_detail ->> 'audit_id'

        IS DISTINCT FROM v_update_audit_id::text

    THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Assigned PM access';

    END IF;


    RAISE NOTICE
        'TEST 07 PASS: Assigned PM historical access';


    -- ========================================================
    -- TEST 08: Inactive account restrictions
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

        PERFORM public.list_audit_history();

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: Inactive account access';

    END IF;


    RAISE NOTICE
        'TEST 08 PASS: Inactive account restrictions';


    -- Restore original PM identity.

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
    -- TEST 09: Report generation audit retrieval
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

        'Complete audit verification stage'

    );


    v_result :=
        public.get_project_completion_eligibility(

            v_project_id

        );


    PERFORM public.complete_project(

        v_project_id,

        v_today,

        jsonb_build_object(

            'executive_summary',

            'Audit History verification completed'

        ),

        v_result ->> 'snapshot_token',

        'Audit verification completion'

    );


    v_preview :=
        public.preview_completed_project_report(

            v_project_id

        );


    v_result :=
        public.generate_completed_project_report(

            v_project_id,

            v_preview ->> 'snapshot_token',

            'Audit verification report'

        );


    v_report_id := (

        v_result ->> 'report_id'

    )::uuid;


    v_result :=
        public.get_project_report_audit(v_report_id);


    IF (v_result ->> 'has_generation_audit')::boolean
        IS DISTINCT FROM true

    OR (v_result ->> 'audit_integrity_valid')::boolean
        IS DISTINCT FROM true

    OR v_result #>> '{audit,action_type}'

        IS DISTINCT FROM 'report_generated'

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Report generation audit';

    END IF;


    RAISE NOTICE
        'TEST 09 PASS: Report generation audit';


    -- ========================================================
    -- TEST 10: Owner access after project deletion
    -- ========================================================

    v_result :=
        public.get_project_details(v_project_id);


    v_preview :=
        public.preview_deletion(v_project_id, NULL);


    PERFORM public.delete_project(

        v_project_id,

        (
            v_result #>> '{project,updated_at}'
        )::timestamptz,

        'Audit verification project deletion',

        v_preview ->> 'snapshot_token'

    );


    v_result :=
        public.get_audit_project_details(v_project_id);


    IF (v_result ->> 'is_deleted')::boolean
        IS DISTINCT FROM true

    OR (v_result ->> 'can_access_live_project')::boolean
        IS DISTINCT FROM false

    OR (v_result ->> 'preserved_report_count')::integer
        IS DISTINCT FROM 1

    OR v_result ->> 'deletion_reason'

        IS DISTINCT FROM
            'Audit verification project deletion'

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Deleted project history';

    END IF;


    v_result := public.list_audit_projects(

        p_search => v_search,

        p_visibility => 'deleted'

    );


    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Deleted project discovery';

    END IF;


    v_result := public.list_audit_history(

        p_project_id => v_project_id,

        p_action_type => 'project_deleted'

    );


    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Project deletion audit';

    END IF;


    v_result :=
        public.get_project_report_audit(v_report_id);


    IF (v_result ->> 'audit_integrity_valid')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Preserved report audit';

    END IF;


    v_result := public.list_audit_history(

        p_project_id => v_project_id,

        p_include_deleted_projects => false

    );


    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 0

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Deleted project exclusion';

    END IF;


    -- Ordinary report access must remain restricted.

    v_blocked := false;

    BEGIN

        PERFORM public.get_project_report(v_report_id);

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Historical access restored live access';

    END IF;


    RAISE NOTICE
        'TEST 10 PASS: Owner-only deleted project history';


    -- ========================================================
    -- TEST 11: Former member historical isolation
    -- ========================================================

    FOR v_detail IN

        SELECT jsonb_build_object('user_id', member_id)

        FROM unnest(

            ARRAY[v_tet, v_pm2]

        ) AS members(member_id)

    LOOP

        PERFORM set_config(

            'request.jwt.claim.sub',

            v_detail ->> 'user_id',

            true

        );


        PERFORM set_config(

            'request.jwt.claims',

            jsonb_build_object(

                'sub', v_detail ->> 'user_id',

                'role', 'authenticated'

            )::text,

            true

        );


        v_result := public.list_audit_projects(

            p_search => v_search,

            p_visibility => 'deleted'

        );


        IF (v_result ->> 'total_count')::integer
            IS DISTINCT FROM 0

        THEN

            RAISE EXCEPTION
                'TEST 11 FAIL: Deleted project discovery leak';

        END IF;


        v_result := public.list_audit_history(

            p_entity_id => v_project_id

        );


        IF (v_result ->> 'total_count')::integer
            IS DISTINCT FROM 0

        THEN

            RAISE EXCEPTION
                'TEST 11 FAIL: Centralized audit leak';

        END IF;


        v_blocked := false;

        BEGIN

            PERFORM public.get_audit_entry(

                v_update_audit_id

            );

        EXCEPTION

            WHEN SQLSTATE '42501' THEN

                v_blocked := true;

        END;


        IF NOT v_blocked THEN

            RAISE EXCEPTION
                'TEST 11 FAIL: Former member audit access';

        END IF;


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
                'TEST 11 FAIL: Former member report audit access';

        END IF;

    END LOOP;


    RAISE NOTICE
        'TEST 11 PASS: Former member historical isolation';


    -- ========================================================
    -- TEST 12: Direct audit mutation restrictions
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

        UPDATE public.audit_logs

        SET reason = 'Unauthorized audit modification'

        WHERE id = v_update_audit_id;

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 12 FAIL: Direct audit modification';

    END IF;


    v_blocked := false;

    BEGIN

        DELETE FROM public.audit_logs

        WHERE id = v_update_audit_id;

    EXCEPTION

        WHEN SQLSTATE '42501' THEN

            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 12 FAIL: Direct audit deletion';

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
        'TEST 12 PASS: Direct audit mutation restrictions';

END;
$test$;


RESET ROLE;


SET CONSTRAINTS ALL IMMEDIATE;


-- ============================================================
-- TEST 13: Historical preservation and permissions
-- ============================================================

DO $final$
DECLARE

    v_project_id uuid :=

        current_setting('pms.test_project_id')::uuid;

    v_report_id uuid :=

        current_setting('pms.test_report_id')::uuid;

    v_rpc_count integer;

BEGIN

    IF NOT EXISTS (

        SELECT 1

        FROM public.projects p

        WHERE p.id = v_project_id

          AND p.is_deleted

    )

    OR NOT EXISTS (

        SELECT 1

        FROM public.audit_logs a

        WHERE a.project_id = v_project_id

          AND a.action_type::text = 'project_deleted'

    )

    OR private.verify_project_report_integrity(

        v_report_id

    ) IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 13 FAIL: Historical preservation';

    END IF;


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


    IF v_rpc_count <> 54 THEN

        RAISE EXCEPTION
            'TEST 13 FAIL: Expected 54 RPCs, found %',
            v_rpc_count;

    END IF;


    IF has_function_privilege(

        'anon',

        'public.get_audit_entry(uuid)',

        'EXECUTE'

    )

    OR has_function_privilege(

        'authenticated',

        'private.can_access_project_audit(uuid)',

        'EXECUTE'

    )

    OR has_table_privilege(

        'authenticated',

        'public.audit_logs',

        'SELECT, INSERT, UPDATE, DELETE, TRUNCATE'

    )

    THEN

        RAISE EXCEPTION
            'TEST 13 FAIL: Final privilege boundary';

    END IF;


    RAISE NOTICE
        'TEST 13 PASS: Historical preservation and permissions';


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 13 AUDIT HISTORY AUTHORIZATION CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$final$;


ROLLBACK;
