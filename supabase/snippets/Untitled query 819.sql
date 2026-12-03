
BEGIN;

DO $test$
DECLARE
    v_pm uuid;
    v_project uuid;
    v_activity uuid;
    v_required_definition uuid;
    v_optional_definition uuid;
    v_locked_definition uuid;

    v_token text;
    v_result jsonb;
    v_today date := private.application_today();

    v_blocked boolean;
BEGIN

    -- Authenticate the test Project Manager.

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


    -- TEST 01: Create a valid project with required,
    -- optional and locked planned-date fields.

    v_project := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code',
                    'CF-FINAL-' || gen_random_uuid()::text,
                'name', 'Final Custom Field Verification',
                'planned_start_date', v_today,
                'planned_completion_date', v_today + 90
            ),

            'custom_field_definitions',
                jsonb_build_array(

                    jsonb_build_object(
                        'field_key', 'reference',
                        'field_label', 'Required Reference',
                        'field_type', 'text',
                        'field_scope', 'both',
                        'is_required', true
                    ),

                    jsonb_build_object(
                        'field_key', 'notes',
                        'field_label', 'Optional Notes',
                        'field_type', 'text',
                        'field_scope', 'project',
                        'is_required', false
                    ),

                    jsonb_build_object(
                        'field_key', 'baseline_date',
                        'field_label', 'Baseline Date',
                        'field_type', 'planned_date',
                        'field_scope', 'project',
                        'is_required', true
                    )

                ),

            'custom_fields', jsonb_build_object(
                'reference', 'Project reference',
                'notes', 'Optional project notes',
                'baseline_date', v_today + 30
            ),

            'activities', jsonb_build_array(
                jsonb_build_object(
                    'name', 'Verification Stage',
                    'planned_completion_date', v_today + 60,
                    'custom_fields', jsonb_build_object(
                        'reference', 'Stage reference'
                    )
                )
            )

        )
    );

    SELECT id INTO STRICT v_activity
    FROM public.activities
    WHERE project_id = v_project
      AND name = 'Verification Stage';

    SELECT id INTO STRICT v_required_definition
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'reference';

    SELECT id INTO STRICT v_optional_definition
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'notes';

    SELECT id INTO STRICT v_locked_definition
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'baseline_date';

    RAISE NOTICE 'TEST 01 PASS: Valid project created';


    -- TEST 02: Execute deferred constraints now.

    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;

    RAISE NOTICE 'TEST 02 PASS: Deferred validation succeeded';


    -- TEST 03: Reject an empty required value.

    v_token := private.get_custom_field_value_snapshot(
        v_project,
        NULL,
        v_required_definition
    );

    v_blocked := false;

    BEGIN

        PERFORM public.upsert_custom_field_value(
            v_project,
            NULL,
            v_required_definition,
            to_jsonb('   '::text),
            v_token,
            'Required field verification'
        );

        SET CONSTRAINTS ALL IMMEDIATE;

    EXCEPTION
        WHEN SQLSTATE '22023'
          OR SQLSTATE '23514' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 03 FAIL: Empty required value accepted';
    END IF;

    RAISE NOTICE 'TEST 03 PASS: Empty required value rejected';


    -- TEST 04: Reject required field removal.

    v_blocked := false;

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            NULL,
            v_required_definition,
            v_token,
            'Required field removal verification'
        );

    EXCEPTION
        WHEN SQLSTATE '23514'
          OR SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 04 FAIL: Required value removed';
    END IF;

    RAISE NOTICE 'TEST 04 PASS: Required removal blocked';


    -- TEST 05: Reject direct creation of an activity
    -- without its required custom field.
    --
    -- This specifically verifies Migration 52 rather
    -- than relying only on existing RPC validation.

    v_blocked := false;

    BEGIN

        INSERT INTO public.activities (
            project_id,
            name,
            sort_order,
            planned_completion_date,
            created_by,
            updated_by
        )
        VALUES (
            v_project,
            'Invalid Activity Without Required Fields',
            100,
            v_today + 45,
            v_pm,
            v_pm
        );

        SET CONSTRAINTS ALL IMMEDIATE;

    EXCEPTION
        WHEN SQLSTATE '22023'
          OR SQLSTATE '23514' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 05 FAIL: Missing required activity field accepted';
    END IF;

    RAISE NOTICE 'TEST 05 PASS: Deferred integrity enforced';


    -- TEST 06: Reject deactivation of a locked field.

    v_token :=
        private.get_custom_field_definition_snapshot(
            v_project,
            v_locked_definition
        );

    v_blocked := false;

    BEGIN

        PERFORM public.deactivate_custom_field_definition(
            v_project,
            v_locked_definition,
            v_token,
            'Locked field deactivation verification'
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN
        RAISE EXCEPTION
            'TEST 06 FAIL: Locked definition deactivated';
    END IF;

    RAISE NOTICE 'TEST 06 PASS: Locked definition protected';


    -- TEST 07: Remove an optional value successfully.

    v_token := private.get_custom_field_value_snapshot(
        v_project,
        NULL,
        v_optional_definition
    );

    v_result := public.remove_custom_field_value(
        v_project,
        NULL,
        v_optional_definition,
        v_token,
        'Optional field verification'
    );

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM true
    THEN
        RAISE EXCEPTION
            'TEST 07 FAIL: Optional removal failed';
    END IF;

    RAISE NOTICE 'TEST 07 PASS: Optional removal allowed';


    -- TEST 08: Deactivate the optional definition.

    v_token :=
        private.get_custom_field_definition_snapshot(
            v_project,
            v_optional_definition
        );

    v_result :=
        public.deactivate_custom_field_definition(
            v_project,
            v_optional_definition,
            v_token,
            'Final deactivation verification'
        );

    IF (v_result ->> 'deactivated')::boolean
        IS DISTINCT FROM true
    THEN
        RAISE EXCEPTION
            'TEST 08 FAIL: Deactivation failed';
    END IF;

    RAISE NOTICE 'TEST 08 PASS: Optional definition deactivated';


    -- TEST 09: Verify final required field integrity.

    PERFORM private.enforce_project_required_custom_fields(
        v_project
    );

    SET CONSTRAINTS ALL IMMEDIATE;

    RAISE NOTICE 'TEST 09 PASS: Final integrity verified';


    -- TEST 10: Verify historical and audit protection.

    IF private.get_custom_field_value_revision(
        v_project,
        NULL,
        v_optional_definition
    ) <> 2 THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Revision history incorrect';

    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND field_definition_id = v_locked_definition
          AND is_locked = true
    ) THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Locked value not preserved';

    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.audit_logs
        WHERE project_id = v_project
          AND reason = 'Optional field verification'
          AND before_data IS NOT NULL
          AND after_data IS NULL
    ) THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Removal audit missing';

    END IF;

    RAISE NOTICE 'TEST 10 PASS: History and audit verified';

    RAISE NOTICE '====================================';
    RAISE NOTICE 'ALL 10 CONSOLIDATED CHECKS PASSED';
    RAISE NOTICE '====================================';

END;
$test$;

ROLLBACK;
