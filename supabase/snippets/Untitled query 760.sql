
BEGIN;

DO $test$
DECLARE
    v_pm uuid;
    v_project uuid;
    v_definition uuid;
    v_token text;
    v_result jsonb;
    v_today date := private.application_today();
BEGIN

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

    -- Create temporary project.

    v_project := public.create_project(
        jsonb_build_object(
            'project', jsonb_build_object(
                'project_code',
                    'CF-DEACTIVATE-' || gen_random_uuid()::text,
                'name', 'Deactivation Verification',
                'planned_start_date', v_today,
                'planned_completion_date', v_today + 90
            ),
            'custom_field_definitions',
                jsonb_build_array(
                    jsonb_build_object(
                        'field_key', 'reference',
                        'field_label', 'Reference',
                        'field_type', 'text',
                        'field_scope', 'project',
                        'is_required', false
                    )
                ),
            'custom_fields', jsonb_build_object(
                'reference', 'Preserved historical value'
            )
        )
    );

    SELECT id INTO STRICT v_definition
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'reference';

    v_token :=
        private.get_custom_field_definition_snapshot(
            v_project,
            v_definition
        );

    -- Deactivate the custom field.

    v_result :=
        public.deactivate_custom_field_definition(
            v_project,
            v_definition,
            v_token,
            'Field no longer required'
        );

    -- Verify successful deactivation.

    IF (v_result ->> 'deactivated')::boolean
        IS DISTINCT FROM true
    THEN
        RAISE EXCEPTION 'Deactivation failed';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_definitions
        WHERE id = v_definition
          AND is_active = false
    ) THEN
        RAISE EXCEPTION 'Definition remains active';
    END IF;

    -- Verify historical value preservation.

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND field_definition_id = v_definition
          AND field_value =
              to_jsonb('Preserved historical value'::text)
    ) THEN
        RAISE EXCEPTION 'Historical value lost';
    END IF;

    -- Verify revision preservation.

    IF private.get_custom_field_value_revision(
        v_project,
        NULL,
        v_definition
    ) <> 1 THEN
        RAISE EXCEPTION 'Unexpected revision change';
    END IF;

    -- Verify Audit History.

    IF NOT EXISTS (
        SELECT 1
        FROM public.audit_logs
        WHERE project_id = v_project
          AND entity_id = v_definition
          AND reason = 'Field no longer required'
          AND after_data ->> 'is_active' = 'false'
    ) THEN
        RAISE EXCEPTION 'Deactivation audit missing';
    END IF;

    -- Verify exclusion from active field retrieval.

    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(
            public.get_custom_field_definitions(
                v_project, false
            ) -> 'definitions'
        ) AS f(value)
        WHERE f.value ->> 'id' = v_definition::text
    ) THEN
        RAISE EXCEPTION 'Inactive field still visible';
    END IF;

    RAISE NOTICE 'ALL DEACTIVATION CHECKS PASSED';

END;
$test$;

ROLLBACK;

SELECT
    'PASS' AS result,
    'Custom field deactivation verified' AS verification;
