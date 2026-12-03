
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_project uuid;
    v_activity uuid;
    v_definition uuid;
    v_value_id uuid;

    v_today date := private.application_today();

    v_activity_updated_at timestamptz;

    v_snapshot jsonb;
    v_snapshot_token text;
    v_value_token text;

    v_result jsonb;

    v_rpc_blocked boolean := false;
    v_direct_delete_blocked boolean := false;

    v_before_revision bigint;
    v_before_audits bigint;

    v_error_state text;
    v_error_message text;

BEGIN

    -- Authenticate as the existing local test PM.

    SELECT p.id INTO STRICT v_pm
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.role = 'project_manager'
      AND p.is_active = true;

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


    -- TEST 01: Create isolated historical fixture.

    v_project := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code',
                    'CF-HISTORY-DIAG-' ||
                    gen_random_uuid()::text,
                'name', 'Historical Protection Diagnostic',
                'planned_start_date', v_today,
                'planned_completion_date', v_today + 90
            ),

            'custom_field_definitions',
                jsonb_build_array(
                    jsonb_build_object(
                        'field_key', 'historical_reference',
                        'field_label', 'Historical Reference',
                        'field_type', 'text',
                        'field_scope', 'activity',
                        'is_required', false
                    )
                ),

            'activities',
                jsonb_build_array(
                    jsonb_build_object(
                        'name', 'Historical Activity',
                        'planned_completion_date',
                            v_today + 30,
                        'custom_fields',
                            jsonb_build_object(
                                'historical_reference',
                                'Preserve this historical value'
                            )
                    )
                )

        )
    );

    SELECT id, updated_at
    INTO STRICT v_activity, v_activity_updated_at
    FROM public.activities
    WHERE project_id = v_project
      AND name = 'Historical Activity';

    SELECT id INTO STRICT v_definition
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'historical_reference';

    SELECT id INTO STRICT v_value_id
    FROM public.custom_field_values
    WHERE project_id = v_project
      AND activity_id = v_activity
      AND field_definition_id = v_definition;

    RAISE NOTICE 'TEST 01 PASS: Historical fixture created';


    -- TEST 02: Capture valid pre-deletion snapshot.

    v_value_token :=
        private.get_custom_field_value_snapshot(
            v_project,
            v_activity,
            v_definition
        );

    IF v_value_token IS NULL THEN
        RAISE EXCEPTION 'TEST 02 FAIL';
    END IF;

    RAISE NOTICE 'TEST 02 PASS: Value snapshot captured';


    -- TEST 03: Soft-delete the activity.

    v_snapshot := public.preview_deletion(
        v_project,
        v_activity
    );

    v_snapshot_token := coalesce(
        v_snapshot ->> 'snapshot_token',
        v_snapshot ->> 'token',
        v_snapshot ->> 'deletion_snapshot_token'
    );

    IF v_snapshot_token IS NULL THEN

        RAISE EXCEPTION
            'Deletion preview token not found: %',
            v_snapshot;

    END IF;

    -- Resolve the installed argument order dynamically.

    SELECT pg_get_function_arguments(p.oid)
    INTO STRICT v_error_message
    FROM pg_proc p
    JOIN pg_namespace n
        ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'delete_activity'
      AND p.pronargs = 5;

    IF strpos(v_error_message, 'p_reason') > 0
       AND strpos(v_error_message, 'p_expected_snapshot_token') > 0
    THEN

        IF strpos(v_error_message, 'p_reason')
           <
           strpos(v_error_message, 'p_expected_snapshot_token')
        THEN

            v_result := public.delete_activity(
                v_project,
                v_activity,
                v_activity_updated_at,
                'Historical diagnostic: activity deletion',
                v_snapshot_token
            );

        ELSE

            v_result := public.delete_activity(
                v_project,
                v_activity,
                v_activity_updated_at,
                v_snapshot_token,
                'Historical diagnostic: activity deletion'
            );

        END IF;

    ELSE

        RAISE EXCEPTION
            'Inspect deletion argument names: %',
            v_error_message;

    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.activities
        WHERE id = v_activity
          AND is_deleted = true
    ) THEN

        RAISE EXCEPTION 'TEST 03 FAIL';

    END IF;

    RAISE NOTICE 'TEST 03 PASS: Activity soft-deleted';


    -- TEST 04: Historical value remains intact.

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE id = v_value_id
          AND field_value =
              to_jsonb(
                  'Preserve this historical value'::text
              )
    ) THEN

        RAISE EXCEPTION 'TEST 04 FAIL';

    END IF;

    RAISE NOTICE 'TEST 04 PASS: Historical value retained';


    -- Capture revision and audit state.

    v_before_revision :=
        private.get_custom_field_value_revision(
            v_project,
            v_activity,
            v_definition
        );

    SELECT count(*) INTO v_before_audits
    FROM public.audit_logs
    WHERE project_id = v_project;


    -- TEST 05: Removal RPC must reject deleted target.

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            v_activity,
            v_definition,
            v_value_token,
            'Historical diagnostic: RPC removal'
        );

        RAISE EXCEPTION
            USING
                ERRCODE = 'P9001',
                MESSAGE = 'RPC unexpectedly allowed removal';

    EXCEPTION

        WHEN SQLSTATE 'P9001' THEN

            v_rpc_blocked := false;

        WHEN OTHERS THEN

            GET STACKED DIAGNOSTICS
                v_error_state = RETURNED_SQLSTATE,
                v_error_message = MESSAGE_TEXT;

            IF v_error_state IN (
                '42501',
                '22023',
                'P0002',
                '23514'
            ) THEN

                v_rpc_blocked := true;

                RAISE NOTICE
                    'RPC rejection: % - %',
                    v_error_state,
                    v_error_message;

            ELSE

                RAISE;

            END IF;

    END;

    IF NOT v_rpc_blocked THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Historical RPC removal allowed';

    END IF;

    RAISE NOTICE 'TEST 05 PASS: Historical RPC removal denied';


    -- TEST 06: Direct deletion diagnostic.
    --
    -- This operation targets only the temporary fixture.
    -- Even if deletion succeeds, it is rolled back.

    BEGIN

        DELETE FROM public.custom_field_values
        WHERE id = v_value_id
          AND project_id = v_project;

        IF NOT FOUND THEN

            RAISE EXCEPTION
                'TEST 06 FAIL: Diagnostic row not found';

        END IF;

        RAISE EXCEPTION
            USING
                ERRCODE = 'P9002',
                MESSAGE = 'Intentional diagnostic rollback';

    EXCEPTION

        WHEN SQLSTATE 'P9002' THEN

            v_direct_delete_blocked := false;

        WHEN SQLSTATE '42501'
          OR SQLSTATE '23514'
          OR SQLSTATE '22023'
          OR SQLSTATE 'P0002' THEN

            v_direct_delete_blocked := true;

            GET STACKED DIAGNOSTICS
                v_error_state = RETURNED_SQLSTATE,
                v_error_message = MESSAGE_TEXT;

            RAISE NOTICE
                'Direct deletion rejection: % - %',
                v_error_state,
                v_error_message;

    END;


    IF v_direct_delete_blocked THEN

        RAISE NOTICE
            'TEST 06: HISTORICAL_TRIGGER_PROTECTION_PRESENT';

    ELSE

        RAISE NOTICE
            'TEST 06: HISTORICAL_TRIGGER_GAP_CONFIRMED';

    END IF;


    -- TEST 07: Diagnostic rollback preserves value.

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE id = v_value_id
    ) THEN

        RAISE EXCEPTION 'TEST 07 FAIL';

    END IF;

    RAISE NOTICE 'TEST 07 PASS: Historical value preserved';


    -- TEST 08: Revision state unchanged.

    IF private.get_custom_field_value_revision(
        v_project,
        v_activity,
        v_definition
    ) <> v_before_revision

    THEN

        RAISE EXCEPTION 'TEST 08 FAIL';

    END IF;

    RAISE NOTICE 'TEST 08 PASS: Revision preserved';


    -- TEST 09: Audit state unchanged.

    IF (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
    ) <> v_before_audits

    THEN

        RAISE EXCEPTION 'TEST 09 FAIL';

    END IF;

    RAISE NOTICE 'TEST 09 PASS: Audit state preserved';


    RAISE NOTICE '======================================';

    RAISE NOTICE
        'RPC_HISTORICAL_REMOVAL_BLOCKED = %',
        v_rpc_blocked;

    RAISE NOTICE
        'DIRECT_HISTORICAL_REMOVAL_BLOCKED = %',
        v_direct_delete_blocked;

    RAISE NOTICE 'DIAGNOSTIC COMPLETED';
    RAISE NOTICE 'ROLLING BACK ALL TEST DATA';
    RAISE NOTICE '======================================';

END;
$test$;

ROLLBACK;
