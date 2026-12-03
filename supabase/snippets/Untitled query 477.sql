
BEGIN;

CREATE TEMP TABLE removal_snapshot_diagnostic (
    initial_token text,
    populated_token text,
    final_token text
) ON COMMIT DROP;

DO $test$
DECLARE
    v_pm uuid;
    v_project uuid;
    v_definition uuid;

    v_initial_token text;
    v_populated_token text;
    v_final_token text;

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

    -- Create isolated test project with an empty optional field.

    v_project := public.create_project(
        jsonb_build_object(
            'project', jsonb_build_object(
                'project_code',
                    'CF-ABA-' || gen_random_uuid()::text,
                'name', 'Snapshot Security Diagnostic',
                'planned_start_date', v_today,
                'planned_completion_date', v_today + 90
            ),
            'custom_field_definitions',
                jsonb_build_array(
                    jsonb_build_object(
                        'field_key', 'snapshot_reference',
                        'field_label', 'Snapshot Reference',
                        'field_type', 'text',
                        'field_scope', 'project',
                        'is_required', false
                    )
                )
        )
    );

    SELECT id INTO STRICT v_definition
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'snapshot_reference';

    -- Capture original empty-state token.

    v_initial_token :=
        private.get_custom_field_value_snapshot(
            v_project,
            NULL,
            v_definition
        );

    -- Populate the empty field.

    v_result := public.upsert_custom_field_value(
        v_project,
        NULL,
        v_definition,
        to_jsonb('Temporary snapshot value'::text),
        v_initial_token,
        'Snapshot diagnostic: creation'
    );

    v_populated_token :=
        v_result ->> 'value_snapshot_token';

    -- Remove the populated field.

    v_result := public.remove_custom_field_value(
        v_project,
        NULL,
        v_definition,
        v_populated_token,
        'Snapshot diagnostic: removal'
    );

    v_final_token :=
        v_result ->> 'value_snapshot_token';

    IF v_initial_token IS NULL
       OR v_populated_token IS NULL
       OR v_final_token IS NULL
       OR v_initial_token = v_populated_token
       OR v_populated_token = v_final_token
       OR (v_result ->> 'has_value')::boolean
           IS DISTINCT FROM false
    THEN
        RAISE EXCEPTION
            'Snapshot diagnostic integrity failure';
    END IF;

    INSERT INTO removal_snapshot_diagnostic
    VALUES (
        v_initial_token,
        v_populated_token,
        v_final_token
    );

END;
$test$;

SELECT
    initial_token,
    populated_token,
    final_token,

    initial_token = final_token
        AS empty_snapshot_reused,

    CASE
        WHEN initial_token = final_token
        THEN 'ABA_LIMITATION_CONFIRMED'
        ELSE 'ABA_LIMITATION_NOT_DETECTED'
    END AS diagnostic_result

FROM removal_snapshot_diagnostic;

ROLLBACK;
