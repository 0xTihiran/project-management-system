
BEGIN;


-- Prepare temporary project fixtures.

DO $setup$
DECLARE
    v_pm uuid;
    v_pm2 uuid;
    v_tet uuid;
    v_inactive uuid;

    v_project_a uuid;
    v_project_b uuid;
    v_deleted_activity uuid;
    v_updated_at timestamptz;
    v_preview jsonb;

    v_today date := private.application_today();

BEGIN

    SELECT p.id INTO STRICT v_pm
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.is_active;

    SELECT p.id INTO STRICT v_pm2
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm2.test@example.com'
      AND p.is_active;

    SELECT p.id INTO STRICT v_tet
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'tet.test@example.com'
      AND p.is_active;

    SELECT p.id INTO STRICT v_inactive
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'tet.inactive@example.com'
      AND NOT p.is_active;


    -- Authenticate as primary PM.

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


    -- Project A: owned by PM and assigned to TET.

    v_project_a := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code',
                    'RLS-A-' || gen_random_uuid()::text,

                'name', 'RLS Authorized Project',

                'status', 'in_progress',

                'planned_start_date', v_today - 10,

                'planned_completion_date', v_today + 30

            ),

            'team_members', jsonb_build_array(

                jsonb_build_object('user_id', v_tet)

            ),

            'activities', jsonb_build_array(

                jsonb_build_object(

                    'name', 'Visible Stage',

                    'planned_completion_date',
                        v_today + 15,

                    'children', jsonb_build_array(

                        jsonb_build_object(

                            'name', 'Visible Subpart',

                            'planned_completion_date',
                                v_today + 10

                        )

                    )

                ),

                jsonb_build_object(

                    'name', 'Deleted Stage',

                    'planned_completion_date',
                        v_today + 20

                )

            )

        )

    );


    -- Soft-delete one activity through the existing RPC.

    SELECT id, updated_at

    INTO STRICT v_deleted_activity, v_updated_at

    FROM public.activities

    WHERE project_id = v_project_a

      AND name = 'Deleted Stage';


    v_preview := public.preview_deletion(

        v_project_a,

        v_deleted_activity

    );


    PERFORM public.delete_activity(

        v_project_a,

        v_deleted_activity,

        v_updated_at,

        'RLS verification: activity deletion',

        v_preview ->> 'snapshot_token'

    );


    -- Authenticate as independent PM.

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


    -- Project B: independent project without TET membership.

    v_project_b := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code',
                    'RLS-B-' || gen_random_uuid()::text,

                'name', 'RLS Restricted Project',

                'planned_start_date', v_today,

                'planned_completion_date', v_today + 30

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


    -- Preserve fixture IDs across database role changes.

    PERFORM set_config(
        'pms.test_pm_id', v_pm::text, true
    );

    PERFORM set_config(
        'pms.test_pm2_id', v_pm2::text, true
    );

    PERFORM set_config(
        'pms.test_tet_id', v_tet::text, true
    );

    PERFORM set_config(
        'pms.test_inactive_id', v_inactive::text, true
    );

    PERFORM set_config(
        'pms.test_project_a', v_project_a::text, true
    );

    PERFORM set_config(
        'pms.test_project_b', v_project_b::text, true
    );

    PERFORM set_config(
        'pms.test_deleted_activity',
        v_deleted_activity::text,
        true
    );

END;
$setup$;


SET CONSTRAINTS ALL IMMEDIATE;
SET CONSTRAINTS ALL DEFERRED;


-- TEST 01: Verify the permanent security configuration.

DO $metadata$
BEGIN

    IF (

        SELECT count(*)

        FROM pg_policies

        WHERE schemaname = 'public'

          AND cmd = 'SELECT'

          AND tablename IN (

              'profiles',
              'projects',
              'project_members',
              'activities',
              'planned_baselines',
              'activity_dependencies',
              'project_reminder_settings',
              'notification_dismissals',
              'attachments',
              'custom_field_definitions',
              'custom_field_values',
              'user_preferences',
              'project_closure_details',
              'project_reports'

          )

    ) <> 14

    OR EXISTS (

        SELECT 1

        FROM pg_policies

        WHERE schemaname = 'public'

          AND tablename = 'audit_logs'

    )

    OR EXISTS (

        SELECT 1

        FROM pg_class c

        JOIN pg_namespace n
            ON n.oid = c.relnamespace

        WHERE n.nspname = 'public'

          AND c.relkind = 'r'

          AND NOT c.relrowsecurity

    )

    THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: RLS configuration';

    END IF;


    IF has_table_privilege(

        'authenticated',

        'public.projects',

        'SELECT, INSERT, UPDATE, DELETE'

    )

    OR has_schema_privilege(

        'authenticated',

        'private',

        'USAGE'

    )

    THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Permanent access restrictions';

    END IF;


    RAISE NOTICE
        'TEST 01 PASS: RLS configuration and privilege restrictions';

END;
$metadata$;


-- Temporary grants for actual policy evaluation.
-- These grants will be rolled back.

GRANT SELECT ON TABLE

    public.profiles,
    public.projects,
    public.project_members,
    public.activities,
    public.planned_baselines,
    public.activity_dependencies,
    public.project_reminder_settings,
    public.notification_dismissals,
    public.attachments,
    public.custom_field_definitions,
    public.custom_field_values,
    public.user_preferences,
    public.project_closure_details,
    public.project_reports,
    public.audit_logs

TO authenticated;


SET LOCAL ROLE authenticated;


DO $test$
DECLARE

    v_pm uuid :=
        current_setting('pms.test_pm_id')::uuid;

    v_pm2 uuid :=
        current_setting('pms.test_pm2_id')::uuid;

    v_tet uuid :=
        current_setting('pms.test_tet_id')::uuid;

    v_inactive uuid :=
        current_setting('pms.test_inactive_id')::uuid;

    v_project_a uuid :=
        current_setting('pms.test_project_a')::uuid;

    v_project_b uuid :=
        current_setting('pms.test_project_b')::uuid;

    v_deleted_activity uuid :=
        current_setting(
            'pms.test_deleted_activity'
        )::uuid;

    v_blocked boolean;

BEGIN

    IF current_user <> 'authenticated' THEN

        RAISE EXCEPTION
            'Verification requires authenticated database role';

    END IF;


    -- TEST 02: Project owner visibility and isolation.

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


    IF NOT EXISTS (

        SELECT 1 FROM public.projects

        WHERE id = v_project_a

    )

    OR EXISTS (

        SELECT 1 FROM public.projects

        WHERE id = v_project_b

    )

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Project owner isolation';

    END IF;

    RAISE NOTICE
        'TEST 02 PASS: Project owner visibility and isolation';


    -- TEST 03: Activity hierarchy and soft deletion.

    IF (

        SELECT count(*)

        FROM public.activities

        WHERE project_id = v_project_a

    ) <> 2

    OR EXISTS (

        SELECT 1

        FROM public.activities

        WHERE id = v_deleted_activity

           OR project_id = v_project_b

    )

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Activity visibility';

    END IF;

    RAISE NOTICE
        'TEST 03 PASS: Activity hierarchy and soft deletion';


    -- TEST 04: Baseline and reminder isolation.
    --
    -- Two project baselines and two visible activity
    -- completion baselines are expected.

    IF (

        SELECT count(*)

        FROM public.planned_baselines

        WHERE project_id = v_project_a

    ) <> 4

    OR EXISTS (

        SELECT 1

        FROM public.planned_baselines

        WHERE project_id = v_project_b

           OR activity_id = v_deleted_activity

    )

    OR NOT EXISTS (

        SELECT 1

        FROM public.project_reminder_settings

        WHERE project_id = v_project_a

    )

    OR EXISTS (

        SELECT 1

        FROM public.project_reminder_settings

        WHERE project_id = v_project_b

    )

    THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Supporting record isolation';

    END IF;

    RAISE NOTICE
        'TEST 04 PASS: Baseline and reminder isolation';


    -- TEST 05: Assigned TET read visibility.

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


    IF NOT EXISTS (

        SELECT 1 FROM public.projects

        WHERE id = v_project_a

    )

    OR EXISTS (

        SELECT 1 FROM public.projects

        WHERE id = v_project_b

    )

    OR (

        SELECT count(*)

        FROM public.activities

        WHERE project_id = v_project_a

    ) <> 2

    OR NOT EXISTS (

        SELECT 1

        FROM public.project_members

        WHERE project_id = v_project_a

          AND user_id = v_tet

    )

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Assigned TET visibility';

    END IF;

    RAISE NOTICE
        'TEST 05 PASS: Assigned TET read visibility';


    -- TEST 06: Personal profile and preference isolation.

    IF (

        SELECT count(*) FROM public.profiles

    ) <> 1

    OR NOT EXISTS (

        SELECT 1 FROM public.profiles

        WHERE id = v_tet

    )

    OR EXISTS (

        SELECT 1 FROM public.user_preferences

        WHERE user_id <> v_tet

    )

    OR EXISTS (

        SELECT 1 FROM public.notification_dismissals

        WHERE user_id <> v_tet

    )

    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Personal record isolation';

    END IF;

    RAISE NOTICE
        'TEST 06 PASS: Personal record isolation';


    -- TEST 07: Independent PM isolation.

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


    IF EXISTS (

        SELECT 1 FROM public.projects

        WHERE id = v_project_a

    )

    OR NOT EXISTS (

        SELECT 1 FROM public.projects

        WHERE id = v_project_b

    )

    OR EXISTS (

        SELECT 1 FROM public.activities

        WHERE project_id = v_project_a

    )

    OR EXISTS (

        SELECT 1 FROM public.project_members

        WHERE project_id = v_project_a

    )

    THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Independent PM isolation';

    END IF;

    RAISE NOTICE
        'TEST 07 PASS: Independent PM isolation';


    -- TEST 08: Inactive account protection.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_inactive::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_inactive,
            'role', 'authenticated'
        )::text,
        true
    );


    IF EXISTS (SELECT 1 FROM public.projects)

    OR EXISTS (SELECT 1 FROM public.activities)

    OR EXISTS (SELECT 1 FROM public.profiles)

    OR EXISTS (SELECT 1 FROM public.user_preferences)

    THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: Inactive account visibility';

    END IF;

    RAISE NOTICE
        'TEST 08 PASS: Inactive account protection';


    -- TEST 09: Mutation and Audit History restrictions.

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

        SET name = 'Unauthorized direct update'

        WHERE id = v_project_a;

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;


    IF NOT v_blocked

    OR EXISTS (

        SELECT 1 FROM public.audit_logs

        WHERE project_id = v_project_a

    )

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Mutation or audit restrictions';

    END IF;

    RAISE NOTICE
        'TEST 09 PASS: Mutation and Audit History restrictions';

END;
$test$;


RESET ROLE;


-- Remove TET membership and verify immediate access loss.

DO $remove$
DECLARE

    v_pm uuid :=
        current_setting('pms.test_pm_id')::uuid;

    v_tet uuid :=
        current_setting('pms.test_tet_id')::uuid;

    v_project uuid :=
        current_setting('pms.test_project_a')::uuid;

    v_team jsonb;

BEGIN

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


    v_team := public.get_project_team(v_project);


    PERFORM public.remove_project_member(

        v_project,

        v_tet,

        v_team ->> 'snapshot_token',

        'RLS verification: membership removal'

    );

END;
$remove$;


SET LOCAL ROLE authenticated;


DO $membership$
DECLARE

    v_tet uuid :=
        current_setting('pms.test_tet_id')::uuid;

    v_project uuid :=
        current_setting('pms.test_project_a')::uuid;

BEGIN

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


    IF EXISTS (

        SELECT 1 FROM public.projects

        WHERE id = v_project

    )

    OR EXISTS (

        SELECT 1 FROM public.activities

        WHERE project_id = v_project

    )

    OR EXISTS (

        SELECT 1 FROM public.planned_baselines

        WHERE project_id = v_project

    )

    OR EXISTS (

        SELECT 1 FROM public.project_members

        WHERE project_id = v_project

    )

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Removed member retained access';

    END IF;

    RAISE NOTICE
        'TEST 10 PASS: Immediate membership access revocation';

END;
$membership$;


RESET ROLE;


-- Restore the intended table privilege restrictions
-- before checking the final security configuration.

REVOKE SELECT ON TABLE

    public.profiles,
    public.projects,
    public.project_members,
    public.activities,
    public.planned_baselines,
    public.activity_dependencies,
    public.project_reminder_settings,
    public.notification_dismissals,
    public.attachments,
    public.custom_field_definitions,
    public.custom_field_values,
    public.user_preferences,
    public.project_closure_details,
    public.project_reports,
    public.audit_logs

FROM authenticated;


DO $final$
BEGIN

    -- TEST 11: Final privilege boundary.

    IF EXISTS (

        SELECT 1

        FROM pg_class c

        JOIN pg_namespace n
            ON n.oid = c.relnamespace

        CROSS JOIN (

            VALUES ('anon'), ('authenticated')

        ) r(role_name)

        WHERE n.nspname = 'public'

          AND c.relkind = 'r'

          AND c.relname IN (

              'profiles',
              'projects',
              'project_members',
              'activities',
              'planned_baselines',
              'activity_dependencies',
              'project_reminder_settings',
              'notification_dismissals',
              'attachments',
              'custom_field_definitions',
              'custom_field_values',
              'user_preferences',
              'project_closure_details',
              'project_reports',
              'audit_logs'

          )

          AND (

              has_table_privilege(

                  r.role_name,

                  c.oid,

                  'SELECT, INSERT, UPDATE, DELETE,
                   TRUNCATE, REFERENCES, TRIGGER'

              )

              OR has_any_column_privilege(

                  r.role_name,

                  c.oid,

                  'SELECT, INSERT, UPDATE, REFERENCES'

              )

          )

    )

    OR EXISTS (

        SELECT 1

        FROM pg_proc p

        JOIN pg_namespace n
            ON n.oid = p.pronamespace

        WHERE n.nspname = 'private'

          AND p.prokind = 'f'

          AND (

              has_function_privilege(

                  'anon', p.oid, 'EXECUTE'

              )

              OR (

                  has_function_privilege(

                      'authenticated', p.oid, 'EXECUTE'

                  )

                  AND p.oid NOT IN (

                      'private.rls_has_active_profile()'
                          ::regprocedure,

                      'private.rls_can_read_project(uuid)'
                          ::regprocedure,

                      'private.rls_can_read_activity_target(uuid,uuid)'
                          ::regprocedure,

                      'private.rls_can_read_custom_field_value(uuid,uuid,uuid)'
                          ::regprocedure,

                      'private.rls_can_read_completed_project(uuid)'
                          ::regprocedure

                  )

              )

          )

    )

    OR has_schema_privilege(

        'authenticated', 'private', 'USAGE'

    )

    OR has_schema_privilege(

        'anon', 'private', 'USAGE'

    )

    THEN

        RAISE EXCEPTION
            'TEST 11 FAIL: Final privilege boundary';

    END IF;


    RAISE NOTICE
        'TEST 11 PASS: Final privilege boundary';


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 11 PROJECT-LEVEL RLS CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$final$;


ROLLBACK;
