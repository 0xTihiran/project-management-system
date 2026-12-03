
BEGIN;


-- Prepare temporary fixtures using the administrative role.

DO $setup$
DECLARE

    v_pm uuid;
    v_pm2 uuid;
    v_tet uuid;
    v_inactive uuid;

    v_project_a uuid;
    v_project_b uuid;
    v_stage uuid;
    v_subpart uuid;
    v_restricted_activity uuid;

    v_search text :=
        'READ-' || gen_random_uuid()::text;

    v_today date := private.application_today();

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


    -- Create project A as the primary PM.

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


    v_project_a := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code', v_search || '-A',

                'name', 'Authorized Read Project',

                'status', 'in_progress',

                'priority', 'high',

                'planned_start_date', v_today - 10,

                'planned_completion_date', v_today + 30

            ),

            'team_members', jsonb_build_array(

                jsonb_build_object('user_id', v_tet)

            ),

            'activities', jsonb_build_array(

                jsonb_build_object(

                    'name', 'Main Stage',

                    'planned_completion_date',
                        v_today + 20,

                    'children', jsonb_build_array(

                        jsonb_build_object(

                            'name', 'Nested Subpart',

                            'status', 'in_progress',

                            'progress', 40,

                            'planned_completion_date',
                                v_today + 15

                        )

                    )

                )

            )

        )

    );


    SELECT id INTO STRICT v_stage
    FROM public.activities
    WHERE project_id = v_project_a
      AND parent_id IS NULL;


    SELECT id INTO STRICT v_subpart
    FROM public.activities
    WHERE project_id = v_project_a
      AND parent_id = v_stage;


    -- Create independent project B.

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


    v_project_b := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code', v_search || '-B',

                'name', 'Restricted Read Project',

                'priority', 'low',

                'planned_start_date', v_today,

                'planned_completion_date', v_today + 40

            ),

            'activities', jsonb_build_array(

                jsonb_build_object(

                    'name', 'Restricted Stage',

                    'planned_completion_date',
                        v_today + 20

                )

            )

        )

    );


    SELECT id INTO STRICT v_restricted_activity
    FROM public.activities
    WHERE project_id = v_project_b;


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
        'pms.test_project_a', v_project_a::text, true
    );

    PERFORM set_config(
        'pms.test_project_b', v_project_b::text, true
    );

    PERFORM set_config(
        'pms.test_stage', v_stage::text, true
    );

    PERFORM set_config(
        'pms.test_subpart', v_subpart::text, true
    );

    PERFORM set_config(
        'pms.test_restricted_activity',
        v_restricted_activity::text,
        true
    );

    PERFORM set_config(
        'pms.test_search', v_search, true
    );

END;
$setup$;


SET CONSTRAINTS ALL IMMEDIATE;
SET CONSTRAINTS ALL DEFERRED;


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

    v_project_a uuid :=
        current_setting('pms.test_project_a')::uuid;

    v_project_b uuid :=
        current_setting('pms.test_project_b')::uuid;

    v_stage uuid :=
        current_setting('pms.test_stage')::uuid;

    v_subpart uuid :=
        current_setting('pms.test_subpart')::uuid;

    v_restricted_activity uuid :=
        current_setting(
            'pms.test_restricted_activity'
        )::uuid;

    v_search text :=
        current_setting('pms.test_search');

    v_result jsonb;

    v_blocked boolean;

    v_signature text;

BEGIN

    IF current_user <> 'authenticated' THEN
        RAISE EXCEPTION
            'Authenticated database role required';
    END IF;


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


    -- TEST 01: Authorized listing and calculated progress.

    v_result := public.list_projects(
        p_search => v_search
    );

    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    OR v_result #>> '{projects,0,id}'
        IS DISTINCT FROM v_project_a::text

    OR (
        v_result #>>
            '{projects,0,overall_progress}'
    )::numeric IS DISTINCT FROM 40

    OR (
        v_result #>>
            '{projects,0,can_manage_project}'
    )::boolean IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Authorized project listing';

    END IF;

    RAISE NOTICE
        'TEST 01 PASS: Authorized listing and progress';


    -- TEST 02: Search, filtering and pagination.

    v_result := public.list_projects(

        p_search => lower(v_search),

        p_status => 'in_progress',

        p_priority => 'high',

        p_schedule_health => 'on_track',

        p_sort_by => 'name',

        p_sort_direction => 'asc',

        p_limit => 1

    );

    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    OR jsonb_array_length(v_result -> 'projects')
        IS DISTINCT FROM 1

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Matching filters';

    END IF;


    v_result := public.list_projects(

        p_search => v_search,

        p_priority => 'low'

    );

    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 0

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Priority filtering';

    END IF;


    v_result := public.list_projects(

        p_search => v_search,

        p_limit => 1,

        p_offset => 1

    );

    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    OR jsonb_array_length(v_result -> 'projects')
        IS DISTINCT FROM 0

    OR (v_result ->> 'has_more')::boolean
        IS DISTINCT FROM false

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Pagination';

    END IF;

    RAISE NOTICE
        'TEST 02 PASS: Search, filters and pagination';


    -- TEST 03: Invalid input protection.

    v_blocked := false;

    BEGIN

        PERFORM public.list_projects(
            p_limit => 101
        );

    EXCEPTION
        WHEN SQLSTATE '22023' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 03 FAIL: Invalid page size accepted';
    END IF;


    v_blocked := false;

    BEGIN

        PERFORM public.list_projects(
            p_sort_by => 'invalid_column'
        );

    EXCEPTION
        WHEN SQLSTATE '22023' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 03 FAIL: Invalid sorting accepted';
    END IF;

    RAISE NOTICE
        'TEST 03 PASS: Input validation';


    -- TEST 04: Detailed project retrieval.

    v_result :=
        public.get_project_details(v_project_a);

    IF v_result #>> '{project,id}'
        IS DISTINCT FROM v_project_a::text

    OR (v_result ->> 'activity_count')::integer
        IS DISTINCT FROM 2

    OR (v_result ->> 'main_stage_count')::integer
        IS DISTINCT FROM 1

    OR (v_result ->> 'overall_progress')::numeric
        IS DISTINCT FROM 40

    OR (v_result ->> 'planned_dates_locked')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Project details';

    END IF;

    RAISE NOTICE
        'TEST 04 PASS: Detailed project retrieval';


    -- TEST 05: Nested activity hierarchy.

    v_result :=
        public.get_project_activities(v_project_a);

    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 2

    OR v_result #>> '{activities,0,activity_id}'
        IS DISTINCT FROM v_stage::text

    OR v_result #>> '{activities,1,activity_id}'
        IS DISTINCT FROM v_subpart::text

    OR v_result #>> '{activities,1,parent_id}'
        IS DISTINCT FROM v_stage::text

    OR (
        v_result #>> '{activities,0,progress}'
    )::numeric IS DISTINCT FROM 40

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Nested activity hierarchy';

    END IF;

    RAISE NOTICE
        'TEST 05 PASS: Ordered nested hierarchy';


    -- TEST 06: Individual activity retrieval.

    v_result := public.get_activity_details(
        v_project_a,
        v_subpart
    );

    IF v_result #>> '{activity,id}'
        IS DISTINCT FROM v_subpart::text

    OR v_result ->> 'hierarchy_path'
        IS DISTINCT FROM 'Main Stage / Nested Subpart'

    OR (v_result ->> 'effective_progress')::numeric
        IS DISTINCT FROM 40

    OR (v_result ->> 'is_leaf')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Individual activity details';

    END IF;

    RAISE NOTICE
        'TEST 06 PASS: Individual activity retrieval';


    -- TEST 07: Cross-project identifier protection.

    v_blocked := false;

    BEGIN

        PERFORM public.get_project_details(
            v_project_b
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 07 FAIL: Unauthorized project access';
    END IF;


    v_blocked := false;

    BEGIN

        PERFORM public.get_activity_details(

            v_project_a,

            v_restricted_activity

        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 07 FAIL: Cross-project activity access';
    END IF;

    RAISE NOTICE
        'TEST 07 PASS: Cross-project access protection';


    -- TEST 08: Existing read RPC integration.

    PERFORM public.get_portfolio_dashboard();

    PERFORM public.get_project_dashboard(v_project_a);

    PERFORM public.get_project_progress(v_project_a);

    PERFORM public.get_activity_progress(
        v_project_a, v_stage
    );

    PERFORM public.get_project_team(v_project_a);

    PERFORM public.get_custom_field_definitions(
        v_project_a
    );

    PERFORM public.get_custom_field_values(
        v_project_a
    );

    PERFORM public.get_project_reminder_settings(
        v_project_a
    );

    PERFORM public.get_deadline_notifications();

    PERFORM public.get_project_completion_eligibility(
        v_project_a
    );

    PERFORM public.get_project_closure_details(
        v_project_a
    );

    PERFORM public.get_project_report_eligibility(
        v_project_a
    );

    RAISE NOTICE
        'TEST 08 PASS: Existing read RPC integration';


    -- TEST 09: Assigned TET access.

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


    v_result := public.list_projects(
        p_search => v_search
    );

    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    OR v_result #>> '{projects,0,id}'
        IS DISTINCT FROM v_project_a::text

    OR (
        v_result #>>
            '{projects,0,can_manage_project}'
    )::boolean IS DISTINCT FROM false

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: TET project listing';

    END IF;


    v_result :=
        public.get_project_details(v_project_a);

    IF (v_result ->> 'is_project_read_only')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: TET read-only capability';

    END IF;


    PERFORM public.get_project_activities(
        v_project_a
    );

    PERFORM public.get_activity_details(
        v_project_a, v_subpart
    );

    PERFORM public.get_project_dashboard(
        v_project_a
    );


    v_blocked := false;

    BEGIN

        PERFORM public.get_assignable_project_users(
            v_project_a
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 09 FAIL: TET accessed management directory';
    END IF;

    RAISE NOTICE
        'TEST 09 PASS: Assigned TET read-only access';


    -- TEST 10: Independent PM isolation.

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


    v_result := public.list_projects(
        p_search => v_search
    );

    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1

    OR v_result #>> '{projects,0,id}'
        IS DISTINCT FROM v_project_b::text

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Independent PM isolation';

    END IF;

    RAISE NOTICE
        'TEST 10 PASS: Independent PM isolation';


    -- TEST 11: Inactive account restrictions.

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

        PERFORM public.list_projects();

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 11 FAIL: Inactive account access';
    END IF;

    RAISE NOTICE
        'TEST 11 PASS: Inactive account protection';


    -- TEST 12: Mutation and direct table restrictions.

    FOREACH v_signature IN ARRAY ARRAY[

        'public.create_project(jsonb)',

        'public.update_project(uuid,jsonb,timestamptz,text)',

        'public.update_activity(uuid,uuid,jsonb,timestamptz,text)',

        'public.generate_completed_project_report(uuid,text,text)'

    ]
    LOOP

        IF has_function_privilege(

            'authenticated',

            v_signature,

            'EXECUTE'

        ) THEN

            RAISE EXCEPTION
                'TEST 12 FAIL: Premature mutation grant %',
                v_signature;

        END IF;

    END LOOP;


    IF has_table_privilege(

        'authenticated',

        'public.projects',

        'SELECT, INSERT, UPDATE, DELETE'

    )

    THEN

        RAISE EXCEPTION
            'TEST 12 FAIL: Direct table access';

    END IF;

    RAISE NOTICE
        'TEST 12 PASS: Mutation and table restrictions';

END;
$test$;


RESET ROLE;


-- TEST 13: Final RPC privilege configuration.

DO $final$
DECLARE

    v_rpc_count integer;

BEGIN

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
          'authenticated', p.oid, 'EXECUTE'
      );


    IF v_rpc_count <> 29 THEN

        RAISE EXCEPTION
            'TEST 13 FAIL: Expected 29 authenticated RPCs, found %',
            v_rpc_count;

    END IF;


    IF EXISTS (

        SELECT 1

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
              'anon', p.oid, 'EXECUTE'
          )

    )

    OR has_function_privilege(

        'authenticated',

        'private.require_project_read_access(uuid)',

        'EXECUTE'

    )

    OR has_schema_privilege(

        'authenticated',

        'private',

        'USAGE'

    )

    THEN

        RAISE EXCEPTION
            'TEST 13 FAIL: RPC privilege boundary';

    END IF;


    RAISE NOTICE
        'TEST 13 PASS: Final RPC privilege configuration';


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 13 SECURE APPLICATION READ RPC CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$final$;


ROLLBACK;
