
BEGIN;

DO $test$
DECLARE
    v_pm uuid;
    v_project uuid;
    v_stage uuid;
    v_child uuid;

    v_definition uuid;
    v_planned uuid;
    v_required uuid;
    v_attachment uuid := gen_random_uuid();

    v_today date := private.application_today();

    v_code text :=
        'CF-REMOVE-COMP-' || gen_random_uuid()::text;

    v_case record;
    v_cases jsonb;

    v_definitions jsonb := '[]'::jsonb;
    v_initial_values jsonb := '{}'::jsonb;

    v_original_ids jsonb := '{}'::jsonb;
    v_original_tokens jsonb := '{}'::jsonb;
    v_empty_tokens jsonb := '{}'::jsonb;

    v_original_id uuid;
    v_new_id uuid;

    v_token text;
    v_definition_token text;

    v_result jsonb;
    v_attachment_before jsonb;
    v_attachment_after jsonb;

    v_before_count bigint;
    v_after_count bigint;

    v_test integer := 5;

    v_reason text;
    v_previous_reason text;

    v_empty_before text;
    v_empty_after text;

BEGIN

    -- ========================================================
    -- TEST 01: Active Project Manager
    -- ========================================================

    SELECT p.id INTO STRICT v_pm
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.role = 'project_manager'
      AND p.is_active = true;

    RAISE NOTICE 'TEST 01 PASS: Active PM';


    -- ========================================================
    -- TEST 02: Authentication context
    -- ========================================================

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

    IF auth.uid() IS DISTINCT FROM v_pm THEN
        RAISE EXCEPTION
            'TEST 02 FAIL: PM authentication';
    END IF;

    RAISE NOTICE 'TEST 02 PASS: PM authentication';


    -- ========================================================
    -- Typed test data
    -- ========================================================

    v_cases := jsonb_build_array(

        jsonb_build_object(
            'key', 'optional_text',
            'type', 'text',
            'value', 'Original text',
            'replacement', 'Replacement text',
            'options', '[]'::jsonb
        ),

        jsonb_build_object(
            'key', 'optional_textarea',
            'type', 'textarea',
            'value', E'First line\nSecond line',
            'replacement', E'New line one\nNew line two',
            'options', '[]'::jsonb
        ),

        jsonb_build_object(
            'key', 'optional_number',
            'type', 'number',
            'value', 0,
            'replacement', -25.75,
            'options', '[]'::jsonb
        ),

        jsonb_build_object(
            'key', 'optional_date',
            'type', 'date',
            'value', v_today,
            'replacement', v_today + 5,
            'options', '[]'::jsonb
        ),

        jsonb_build_object(
            'key', 'optional_select',
            'type', 'select',
            'value', 'Pending',
            'replacement', 'Approved',
            'options',
                jsonb_build_array(
                    'Pending', 'Approved', 'Rejected'
                )
        ),

        jsonb_build_object(
            'key', 'optional_multi_select',
            'type', 'multi_select',
            'value',
                jsonb_build_array('Alpha', 'Beta'),
            'replacement',
                jsonb_build_array('Gamma'),
            'options',
                jsonb_build_array(
                    'Alpha', 'Beta', 'Gamma'
                )
        ),

        jsonb_build_object(
            'key', 'optional_checkbox',
            'type', 'checkbox',
            'value', false,
            'replacement', true,
            'options', '[]'::jsonb
        ),

        jsonb_build_object(
            'key', 'optional_url',
            'type', 'url',
            'value', 'https://example.com/original',
            'replacement', 'https://example.com/new',
            'options', '[]'::jsonb
        ),

        jsonb_build_object(
            'key', 'optional_file',
            'type', 'file',
            'value', v_attachment::text,
            'replacement', upper(v_attachment::text),
            'options', '[]'::jsonb
        ),

        jsonb_build_object(
            'key', 'optional_percentage',
            'type', 'percentage',
            'value', 0,
            'replacement', 100,
            'options', '[]'::jsonb
        )

    );


    -- Build field definitions and initial values.

    FOR v_case IN
        SELECT
            item ->> 'key' AS field_key,
            item ->> 'type' AS field_type,
            item -> 'value' AS field_value,
            item -> 'options' AS options
        FROM jsonb_array_elements(v_cases) item
    LOOP

        v_definitions :=
            v_definitions || jsonb_build_array(
                jsonb_build_object(
                    'field_key', v_case.field_key,
                    'field_label', v_case.field_key,
                    'field_type', v_case.field_type,
                    'field_scope', 'both',
                    'is_required', false,
                    'options', v_case.options
                )
            );

        -- File metadata must exist before saving its reference.

        IF v_case.field_type <> 'file' THEN

            v_initial_values :=
                v_initial_values ||
                jsonb_build_object(
                    v_case.field_key,
                    v_case.field_value
                );

        END IF;

    END LOOP;


    -- Add permanent planned date and required fields.

    v_definitions :=
        v_definitions || jsonb_build_array(

            jsonb_build_object(
                'field_key', 'locked_date',
                'field_label', 'Locked Date',
                'field_type', 'planned_date',
                'field_scope', 'project',
                'is_required', false
            ),

            jsonb_build_object(
                'field_key', 'required_reference',
                'field_label', 'Required Reference',
                'field_type', 'text',
                'field_scope', 'both',
                'is_required', true
            )

        );

    v_initial_values :=
        v_initial_values || jsonb_build_object(
            'locked_date', v_today + 30,
            'required_reference', 'Required project value'
        );


    -- ========================================================
    -- TEST 03: Create project and nested activities
    -- ========================================================

    v_project := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code', v_code,
                'name', 'Comprehensive Removal Test',
                'planned_start_date', v_today,
                'planned_completion_date', v_today + 90
            ),

            'custom_field_definitions', v_definitions,

            'custom_fields', v_initial_values,

            'activities', jsonb_build_array(

                jsonb_build_object(
                    'name', 'Stage A',
                    'planned_completion_date', v_today + 60,

                    'custom_fields', jsonb_build_object(
                        'optional_text', 'Stage text',
                        'required_reference', 'Required stage'
                    ),

                    'children', jsonb_build_array(

                        jsonb_build_object(
                            'name', 'Sub-part A.1',
                            'planned_completion_date',
                                v_today + 30,

                            'custom_fields', jsonb_build_object(
                                'optional_text', 'Child text',
                                'required_reference',
                                    'Required child'
                            )
                        )

                    )

                )

            )

        )
    );

    SELECT id INTO STRICT v_stage
    FROM public.activities
    WHERE project_id = v_project
      AND name = 'Stage A'
      AND parent_id IS NULL;

    SELECT id INTO STRICT v_child
    FROM public.activities
    WHERE project_id = v_project
      AND name = 'Sub-part A.1'
      AND parent_id = v_stage;

    IF (
        SELECT count(*)
        FROM public.custom_field_definitions
        WHERE project_id = v_project
    ) <> 12 THEN
        RAISE EXCEPTION
            'TEST 03 FAIL: Definition count';
    END IF;

    RAISE NOTICE 'TEST 03 PASS: Project and hierarchy';


    -- ========================================================
    -- TEST 04: File attachment initialization
    -- ========================================================

    INSERT INTO public.attachments (
        id,
        project_id,
        activity_id,
        original_file_name,
        storage_bucket,
        storage_path,
        mime_type,
        file_size_bytes,
        uploaded_by
    )
    VALUES (
        v_attachment,
        v_project,
        NULL,
        'removal-comprehensive-evidence.pdf',
        'project-attachments',
        v_project::text || '/general/' ||
            v_attachment::text,
        'application/pdf',
        2048,
        v_pm
    );

    SELECT id INTO STRICT v_definition
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'optional_file';

    v_result := public.upsert_custom_field_value(
        v_project,
        NULL,
        v_definition,
        to_jsonb(v_attachment::text),
        private.get_custom_field_value_snapshot(
            v_project, NULL, v_definition
        ),
        'Removal comprehensive: file initialization'
    );

    IF (v_result ->> 'created')::boolean
        IS DISTINCT FROM true
    THEN
        RAISE EXCEPTION
            'TEST 04 FAIL: File initialization';
    END IF;

    SELECT to_jsonb(a)
    INTO STRICT v_attachment_before
    FROM public.attachments a
    WHERE a.id = v_attachment;

    RAISE NOTICE 'TEST 04 PASS: File initialization';


    -- ========================================================
    -- TEST 05: Initial values and snapshots
    -- ========================================================

    FOR v_case IN
        SELECT
            item ->> 'key' AS field_key,
            item -> 'value' AS field_value
        FROM jsonb_array_elements(v_cases) item
    LOOP

        SELECT id INTO STRICT v_definition
        FROM public.custom_field_definitions
        WHERE project_id = v_project
          AND field_key = v_case.field_key;

        SELECT id INTO STRICT v_original_id
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND activity_id IS NULL
          AND field_definition_id = v_definition
          AND field_value = v_case.field_value;

        v_original_ids :=
            v_original_ids || jsonb_build_object(
                v_case.field_key, v_original_id
            );

        v_token :=
            private.get_custom_field_value_snapshot(
                v_project, NULL, v_definition
            );

        IF v_token IS NULL
           OR v_token !~ '^[0-9a-f]{64}$'
        THEN
            RAISE EXCEPTION
                'TEST 05 FAIL: Snapshot for %',
                v_case.field_key;
        END IF;

        v_original_tokens :=
            v_original_tokens || jsonb_build_object(
                v_case.field_key, v_token
            );

    END LOOP;

    RAISE NOTICE 'TEST 05 PASS: All ten initial values';


    -- ========================================================
    -- TESTS 06–15: Remove all ten removable field types
    -- ========================================================

    FOR v_case IN
        SELECT
            item ->> 'key' AS field_key,
            item ->> 'type' AS field_type,
            item -> 'value' AS field_value
        FROM jsonb_array_elements(v_cases) item
    LOOP

        v_test := v_test + 1;

        SELECT id INTO STRICT v_definition
        FROM public.custom_field_definitions
        WHERE project_id = v_project
          AND field_key = v_case.field_key;

        v_original_id :=
            (v_original_ids ->> v_case.field_key)::uuid;

        v_token :=
            v_original_tokens ->> v_case.field_key;

        v_definition_token :=
            private.get_custom_field_definition_snapshot(
                v_project, v_definition
            );

        v_reason :=
            'Removal comprehensive: remove ' ||
            v_case.field_key;

        v_result := public.remove_custom_field_value(
            v_project,
            NULL,
            v_definition,
            v_token,
            v_reason
        );

        IF (v_result ->> 'removed')::boolean
            IS DISTINCT FROM true

        OR (v_result ->> 'changed')::boolean
            IS DISTINCT FROM true

        OR (v_result ->> 'has_value')::boolean
            IS DISTINCT FROM false

        OR (v_result ->> 'is_populated')::boolean
            IS DISTINCT FROM false

        OR (v_result ->> 'can_clear')::boolean
            IS DISTINCT FROM false

        OR (v_result ->> 'can_edit')::boolean
            IS DISTINCT FROM true

        OR v_result -> 'field_value'
            IS DISTINCT FROM 'null'::jsonb

        OR v_result ->> 'removed_value_id'
            IS DISTINCT FROM v_original_id::text

        OR v_result ->> 'value_snapshot_token' IS NULL

        OR v_result ->> 'value_snapshot_token' = v_token

        OR v_result ->> 'definition_snapshot_token'
            IS NOT DISTINCT FROM v_definition_token

        OR EXISTS (
            SELECT 1
            FROM public.custom_field_values
            WHERE id = v_original_id
        )

        THEN
            RAISE EXCEPTION
                'TEST % FAIL: Removal of %',
                v_test, v_case.field_type;
        END IF;

        v_empty_tokens :=
            v_empty_tokens || jsonb_build_object(
                v_case.field_key,
                v_result ->> 'value_snapshot_token'
            );

        -- Verify exact original typed value in Audit History.

        IF (
            SELECT count(*)
            FROM public.audit_logs
            WHERE project_id = v_project
              AND entity_id = v_original_id
              AND entity_type = 'custom_field'
              AND action_type = 'custom_field_updated'
              AND performed_by = v_pm
              AND reason = v_reason
              AND before_data -> 'field_value' =
                  v_case.field_value
              AND after_data IS NULL
        ) <> 1 THEN
            RAISE EXCEPTION
                'TEST % FAIL: Audit for %',
                v_test, v_case.field_type;
        END IF;

        RAISE NOTICE
            'TEST % PASS: % removal and audit',
            v_test, v_case.field_type;

    END LOOP;


    -- ========================================================
    -- TEST 16: Locked planned date protection
    -- ========================================================

    SELECT id INTO STRICT v_planned
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'locked_date';

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            NULL,
            v_planned,
            private.get_custom_field_value_snapshot(
                v_project, NULL, v_planned
            ),
            'Removal comprehensive: locked date attempt'
        );

        RAISE EXCEPTION
            'TEST 16 FAIL: Locked date removed';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;

    END;

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE field_definition_id = v_planned
          AND is_locked = true
          AND field_value = to_jsonb(v_today + 30)
    ) THEN
        RAISE EXCEPTION
            'TEST 16 FAIL: Locked date integrity';
    END IF;

    RAISE NOTICE 'TEST 16 PASS: Locked date protection';


    -- ========================================================
    -- TEST 17: Required value protection
    -- ========================================================

    SELECT id INTO STRICT v_required
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'required_reference';

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            v_child,
            v_required,
            private.get_custom_field_value_snapshot(
                v_project, v_child, v_required
            ),
            'Removal comprehensive: required attempt'
        );

        RAISE EXCEPTION
            'TEST 17 FAIL: Required value removed';

    EXCEPTION
        WHEN SQLSTATE '23514' THEN NULL;

    END;

    RAISE NOTICE 'TEST 17 PASS: Required protection';


    -- ========================================================
    -- TEST 18: Attachment metadata preservation
    -- ========================================================

    SELECT to_jsonb(a)
    INTO STRICT v_attachment_after
    FROM public.attachments a
    WHERE a.id = v_attachment;

    IF v_attachment_after
        IS DISTINCT FROM v_attachment_before
    THEN
        RAISE EXCEPTION
            'TEST 18 FAIL: Attachment modified';
    END IF;

    RAISE NOTICE 'TEST 18 PASS: Attachment preserved';


    -- ========================================================
    -- TEST 19: Definition preservation
    -- ========================================================

    IF (
        SELECT count(*)
        FROM public.custom_field_definitions
        WHERE project_id = v_project
          AND is_active = true
    ) <> 12 THEN
        RAISE EXCEPTION
            'TEST 19 FAIL: Definitions not preserved';
    END IF;

    RAISE NOTICE 'TEST 19 PASS: Definitions preserved';


    -- ========================================================
    -- TEST 20: Nested activity independence
    -- ========================================================

    SELECT id INTO STRICT v_definition
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'optional_text';

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE field_definition_id = v_definition
          AND activity_id = v_stage
          AND field_value = to_jsonb('Stage text'::text)
    )
    OR NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE field_definition_id = v_definition
          AND activity_id = v_child
          AND field_value = to_jsonb('Child text'::text)
    )
    THEN
        RAISE EXCEPTION
            'TEST 20 FAIL: Nested values affected';
    END IF;

    RAISE NOTICE 'TEST 20 PASS: Nested independence';


    -- ========================================================
    -- TEST 21: Aggregate removal Audit History
    -- ========================================================

    IF (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
          AND reason LIKE 'Removal comprehensive: remove %'
          AND entity_type = 'custom_field'
          AND before_data IS NOT NULL
          AND after_data IS NULL
          AND performed_by = v_pm
    ) <> 10 THEN
        RAISE EXCEPTION
            'TEST 21 FAIL: Removal audit count';
    END IF;

    RAISE NOTICE 'TEST 21 PASS: Ten removal audits';


    -- ========================================================
    -- TEST 22: Empty field retrieval
    -- ========================================================

    v_result := public.get_custom_field_values(
        v_project, NULL
    );

    IF jsonb_array_length(v_result -> 'fields') <> 12

    OR (
        SELECT count(*)
        FROM jsonb_array_elements(
            v_result -> 'fields'
        ) f
        WHERE f ->> 'field_key' LIKE 'optional_%'
          AND f ->> 'has_value' = 'false'
          AND f ->> 'can_clear' = 'false'
          AND f ->> 'can_edit' = 'true'
          AND f -> 'field_value' = 'null'::jsonb
          AND f ->> 'snapshot_token' IS NOT NULL
    ) <> 10

    THEN
        RAISE EXCEPTION
            'TEST 22 FAIL: Empty field retrieval';
    END IF;

    RAISE NOTICE 'TEST 22 PASS: Empty field retrieval';


    -- ========================================================
    -- TEST 23: Repeated removal is a no-op
    -- ========================================================

    SELECT count(*) INTO v_before_count
    FROM public.audit_logs
    WHERE project_id = v_project;

    v_result := public.remove_custom_field_value(
        v_project,
        NULL,
        v_definition,
        v_empty_tokens ->> 'optional_text',
        'Removal comprehensive: repeated removal'
    );

    SELECT count(*) INTO v_after_count
    FROM public.audit_logs
    WHERE project_id = v_project;

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM false
    OR v_before_count <> v_after_count
    THEN
        RAISE EXCEPTION
            'TEST 23 FAIL: Repeated removal';
    END IF;

    RAISE NOTICE 'TEST 23 PASS: Repeated removal no-op';


    -- ========================================================
    -- TEST 24: Stale removal rejection
    -- ========================================================

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            NULL,
            v_definition,
            v_original_tokens ->> 'optional_text',
            'Removal comprehensive: stale removal'
        );

        RAISE EXCEPTION
            'TEST 24 FAIL: Stale removal accepted';

    EXCEPTION
        WHEN SQLSTATE '40001' THEN NULL;

    END;

    RAISE NOTICE 'TEST 24 PASS: Stale removal rejected';


    -- ========================================================
    -- TEST 25: Recreate all ten removable values
    -- ========================================================

    FOR v_case IN
        SELECT
            item ->> 'key' AS field_key,
            item ->> 'type' AS field_type,
            item -> 'replacement' AS replacement
        FROM jsonb_array_elements(v_cases) item
    LOOP

        SELECT id INTO STRICT v_definition
        FROM public.custom_field_definitions
        WHERE project_id = v_project
          AND field_key = v_case.field_key;

        v_result := public.upsert_custom_field_value(
            v_project,
            NULL,
            v_definition,
            v_case.replacement,
            v_empty_tokens ->> v_case.field_key,
            'Removal comprehensive: recreate ' ||
                v_case.field_key
        );

        IF (v_result ->> 'created')::boolean
            IS DISTINCT FROM true

        OR (v_result ->> 'changed')::boolean
            IS DISTINCT FROM true

        OR v_result -> 'field_value'
            IS DISTINCT FROM
                CASE
                    WHEN v_case.field_type = 'file'
                    THEN to_jsonb(v_attachment::text)
                    ELSE v_case.replacement
                END

        THEN
            RAISE EXCEPTION
                'TEST 25 FAIL: Recreation of %',
                v_case.field_type;
        END IF;

        RAISE NOTICE
            'TEST 25 DETAIL PASS: % recreated',
            v_case.field_type;

    END LOOP;

    RAISE NOTICE 'TEST 25 PASS: All ten values recreated';


    -- ========================================================
    -- TEST 26: New value identity
    -- ========================================================

    FOR v_case IN
        SELECT item ->> 'key' AS field_key
        FROM jsonb_array_elements(v_cases) item
    LOOP

        SELECT id INTO STRICT v_definition
        FROM public.custom_field_definitions
        WHERE project_id = v_project
          AND field_key = v_case.field_key;

        SELECT id INTO STRICT v_new_id
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND field_definition_id = v_definition
          AND activity_id IS NULL;

        IF v_new_id =
            (v_original_ids ->> v_case.field_key)::uuid
        THEN
            RAISE EXCEPTION
                'TEST 26 FAIL: Original UUID reused';
        END IF;

    END LOOP;

    RAISE NOTICE 'TEST 26 PASS: New value identities';


    -- ========================================================
    -- TEST 27: Historical audit preservation
    -- ========================================================

    IF (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
          AND reason LIKE 'Removal comprehensive: remove %'
          AND before_data IS NOT NULL
          AND after_data IS NULL
    ) <> 10

    OR (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
          AND reason LIKE 'Removal comprehensive: recreate %'
          AND before_data IS NULL
          AND after_data IS NOT NULL
    ) <> 10

    THEN
        RAISE EXCEPTION
            'TEST 27 FAIL: Historical audit preservation';
    END IF;

    RAISE NOTICE 'TEST 27 PASS: Removal and recreation audits';


    -- ========================================================
    -- TEST 28: Maximum removal reason length
    -- ========================================================

    SELECT id INTO STRICT v_definition
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'optional_text';

    v_reason := repeat('R', 2000);

    v_result := public.remove_custom_field_value(
        v_project,
        v_stage,
        v_definition,
        private.get_custom_field_value_snapshot(
            v_project, v_stage, v_definition
        ),
        v_reason
    );

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM true

    OR NOT EXISTS (
        SELECT 1
        FROM public.audit_logs
        WHERE project_id = v_project
          AND reason = v_reason
          AND length(reason) = 2000
          AND after_data IS NULL
    )

    THEN
        RAISE EXCEPTION
            'TEST 28 FAIL: Maximum reason length';
    END IF;

    RAISE NOTICE 'TEST 28 PASS: 2000-character reason';


    -- ========================================================
    -- TEST 29: Excessive reason length rejected
    -- ========================================================

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            v_child,
            v_definition,
            private.get_custom_field_value_snapshot(
                v_project, v_child, v_definition
            ),
            repeat('R', 2001)
        );

        RAISE EXCEPTION
            'TEST 29 FAIL: Excessive reason accepted';

    EXCEPTION
        WHEN SQLSTATE '22023' THEN NULL;

    END;

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE field_definition_id = v_definition
          AND activity_id = v_child
          AND field_value = to_jsonb('Child text'::text)
    ) THEN
        RAISE EXCEPTION
            'TEST 29 FAIL: Child value missing';
    END IF;

    RAISE NOTICE 'TEST 29 PASS: Excessive reason rejected';


    -- ========================================================
    -- TEST 30: Audit context restoration
    -- ========================================================

    v_previous_reason := private.get_audit_reason();

    PERFORM private.set_audit_reason(
        'Outer transaction audit context'
    );

    v_result := public.remove_custom_field_value(
        v_project,
        v_child,
        v_definition,
        private.get_custom_field_value_snapshot(
            v_project, v_child, v_definition
        ),
        '  Removal comprehensive: child removal  '
    );

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM true

    OR private.get_audit_reason()
        IS DISTINCT FROM 'Outer transaction audit context'

    OR NOT EXISTS (
        SELECT 1
        FROM public.audit_logs
        WHERE project_id = v_project
          AND reason = 'Removal comprehensive: child removal'
          AND before_data ->> 'field_value' = 'Child text'
          AND after_data IS NULL
    )

    THEN
        RAISE EXCEPTION
            'TEST 30 FAIL: Audit context restoration';
    END IF;

    PERFORM private.set_audit_reason(v_previous_reason);

    RAISE NOTICE 'TEST 30 PASS: Audit context restored';


    -- ========================================================
    -- TEST 31: Invalid snapshot token rejected
    -- ========================================================

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            NULL,
            v_definition,
            'invalid-snapshot-token',
            'Removal comprehensive: invalid token'
        );

        RAISE EXCEPTION
            'TEST 31 FAIL: Invalid token accepted';

    EXCEPTION
        WHEN SQLSTATE '22023' THEN NULL;

    END;

    RAISE NOTICE 'TEST 31 PASS: Invalid token rejected';


    -- ========================================================
    -- TEST 32: Required field completeness
    -- ========================================================

    PERFORM private.validate_required_custom_fields(
        v_project, NULL
    );

    IF (
        SELECT count(*)
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND field_definition_id = v_required
    ) <> 3 THEN
        RAISE EXCEPTION
            'TEST 32 FAIL: Required values missing';
    END IF;

    RAISE NOTICE 'TEST 32 PASS: Required completeness';


    -- ========================================================
    -- TEST 33: Original baseline preservation
    -- ========================================================

    IF (
        SELECT count(*)
        FROM public.planned_baselines
        WHERE project_id = v_project
    ) <> 4

    OR NOT EXISTS (
        SELECT 1
        FROM public.projects
        WHERE id = v_project
          AND planned_start_date = v_today
          AND planned_completion_date = v_today + 90
    )

    OR NOT EXISTS (
        SELECT 1
        FROM public.activities
        WHERE id = v_stage
          AND planned_completion_date = v_today + 60
    )

    OR NOT EXISTS (
        SELECT 1
        FROM public.activities
        WHERE id = v_child
          AND planned_completion_date = v_today + 30
    )

    OR NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE field_definition_id = v_planned
          AND is_locked = true
          AND field_value = to_jsonb(v_today + 30)
    )

    THEN
        RAISE EXCEPTION
            'TEST 33 FAIL: Original planned dates';
    END IF;

    RAISE NOTICE 'TEST 33 PASS: Original baselines';


    -- ========================================================
    -- TEST 34: Empty-state snapshot diagnostic
    -- ========================================================

    SELECT id INTO STRICT v_definition
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'optional_text';

    v_empty_before :=
        private.get_custom_field_value_snapshot(
            v_project, v_stage, v_definition
        );

    v_result := public.upsert_custom_field_value(
        v_project,
        v_stage,
        v_definition,
        to_jsonb('Temporary cycle value'::text),
        v_empty_before,
        'Removal comprehensive: snapshot cycle creation'
    );

    v_result := public.remove_custom_field_value(
        v_project,
        v_stage,
        v_definition,
        v_result ->> 'value_snapshot_token',
        'Removal comprehensive: snapshot cycle removal'
    );

    v_empty_after :=
        v_result ->> 'value_snapshot_token';

    IF v_empty_before IS NULL
       OR v_empty_after IS NULL
       OR (v_result ->> 'has_value')::boolean
            IS DISTINCT FROM false
    THEN
        RAISE EXCEPTION
            'TEST 34 FAIL: Snapshot diagnostic';
    END IF;

    IF v_empty_before = v_empty_after THEN

        RAISE NOTICE
            'TEST 34 DIAGNOSTIC: EMPTY_SNAPSHOT_REUSED';

    ELSE

        RAISE NOTICE
            'TEST 34 DIAGNOSTIC: EMPTY_SNAPSHOT_CHANGED';

    END IF;

    RAISE NOTICE 'TEST 34 PASS: Diagnostic completed';


    RAISE NOTICE '========================================';
    RAISE NOTICE 'ALL 34 FUNCTIONAL TEST GROUPS PASSED';
    RAISE NOTICE 'ALL TEN REMOVABLE FIELD TYPES VERIFIED';
    RAISE NOTICE 'LOCKED AND REQUIRED VALUES PROTECTED';
    RAISE NOTICE 'ATTACHMENT AND AUDIT HISTORY PRESERVED';
    RAISE NOTICE 'ROLLING BACK ALL TEST RECORDS';
    RAISE NOTICE '========================================';

END;
$test$;

ROLLBACK;
