
BEGIN;

DO $test$
DECLARE
    v_pm uuid;
    v_tet uuid;

    v_project uuid;
    v_stage uuid;
    v_child uuid;

    v_optional uuid;
    v_required uuid;
    v_planned uuid;

    v_original_value_id uuid;
    v_new_value_id uuid;

    v_code text :=
        'CF-REMOVE-PRELIM-' || gen_random_uuid()::text;

    v_today date := private.application_today();

    v_old_token text;
    v_new_token text;
    v_definition_token text;

    v_result jsonb;

    v_before_count bigint;
    v_after_count bigint;

BEGIN

    -- ========================================================
    -- TEST 01: Test account availability
    -- ========================================================

    SELECT p.id INTO STRICT v_pm
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.role = 'project_manager'
      AND p.is_active = true;

    SELECT p.id INTO STRICT v_tet
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'tet.test@example.com'
      AND p.role = 'technical_evaluation_team'
      AND p.is_active = true;

    RAISE NOTICE 'TEST 01 PASS: Test accounts';


    -- ========================================================
    -- TEST 02: PM authentication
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
    -- TEST 03: Create isolated project fixture
    -- ========================================================

    v_project := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code', v_code,
                'name', 'Preliminary Field Removal Test',
                'planned_start_date', v_today,
                'planned_completion_date', v_today + 90
            ),

            'team_members', jsonb_build_array(
                jsonb_build_object(
                    'user_id', v_tet
                )
            ),

            'custom_field_definitions',
                jsonb_build_array(

                    jsonb_build_object(
                        'field_key', 'optional_reference',
                        'field_label', 'Optional Reference',
                        'field_type', 'text',
                        'field_scope', 'both',
                        'is_required', false
                    ),

                    jsonb_build_object(
                        'field_key', 'required_reference',
                        'field_label', 'Required Reference',
                        'field_type', 'text',
                        'field_scope', 'both',
                        'is_required', true
                    ),

                    jsonb_build_object(
                        'field_key', 'inspection_date',
                        'field_label', 'Inspection Date',
                        'field_type', 'planned_date',
                        'field_scope', 'activity',
                        'is_required', false
                    )

                ),

            'custom_fields', jsonb_build_object(
                'optional_reference',
                    'Original project reference',
                'required_reference',
                    'Required project reference'
            ),

            'activities', jsonb_build_array(

                jsonb_build_object(
                    'name', 'Stage A',
                    'planned_completion_date',
                        v_today + 60,

                    'custom_fields', jsonb_build_object(
                        'optional_reference',
                            'Original stage reference',
                        'required_reference',
                            'Required stage reference'
                    ),

                    'children', jsonb_build_array(

                        jsonb_build_object(
                            'name', 'Sub-part A.1',
                            'planned_completion_date',
                                v_today + 30,

                            'custom_fields',
                                jsonb_build_object(
                                    'optional_reference',
                                        'Original child reference',
                                    'required_reference',
                                        'Required child reference',
                                    'inspection_date',
                                        v_today + 20
                                )
                        )

                    )

                )

            )

        )
    );

    IF NOT EXISTS (
        SELECT 1
        FROM public.projects
        WHERE id = v_project
          AND project_manager_id = v_pm
          AND is_deleted = false
    ) THEN
        RAISE EXCEPTION
            'TEST 03 FAIL: Project creation';
    END IF;

    RAISE NOTICE 'TEST 03 PASS: Project creation';


    -- ========================================================
    -- TEST 04: Custom field initialization
    -- ========================================================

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

    SELECT id INTO STRICT v_optional
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'optional_reference';

    SELECT id INTO STRICT v_required
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'required_reference';

    SELECT id INTO STRICT v_planned
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'inspection_date';

    SELECT id INTO STRICT v_original_value_id
    FROM public.custom_field_values
    WHERE project_id = v_project
      AND field_definition_id = v_optional
      AND activity_id IS NULL;

    IF (
        SELECT count(*)
        FROM public.custom_field_values
        WHERE project_id = v_project
    ) <> 7 THEN
        RAISE EXCEPTION
            'TEST 04 FAIL: Initial value count';
    END IF;

    RAISE NOTICE 'TEST 04 PASS: Initial custom fields';


    -- ========================================================
    -- TEST 05: Initial snapshots
    -- ========================================================

    v_old_token :=
        private.get_custom_field_value_snapshot(
            v_project,
            NULL,
            v_optional
        );

    v_definition_token :=
        private.get_custom_field_definition_snapshot(
            v_project,
            v_optional
        );

    IF v_old_token IS NULL
       OR v_old_token !~ '^[0-9a-f]{64}$'
       OR v_definition_token IS NULL
       OR v_definition_token !~ '^[0-9a-f]{64}$'
    THEN
        RAISE EXCEPTION
            'TEST 05 FAIL: Initial snapshots';
    END IF;

    RAISE NOTICE 'TEST 05 PASS: Initial snapshots';


    -- ========================================================
    -- TEST 06: Remove optional project value
    -- ========================================================

    v_result := public.remove_custom_field_value(
        v_project,
        NULL,
        v_optional,
        v_old_token,
        'Removal preliminary: project value removal'
    );

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM true
    OR (v_result ->> 'changed')::boolean
        IS DISTINCT FROM true
    OR v_result ->> 'removed_value_id'
        IS DISTINCT FROM v_original_value_id::text
    THEN
        RAISE EXCEPTION
            'TEST 06 FAIL: Optional value removal';
    END IF;

    RAISE NOTICE 'TEST 06 PASS: Optional project removal';


    -- ========================================================
    -- TEST 07: Empty field response
    -- ========================================================

    IF (v_result ->> 'has_value')::boolean
        IS DISTINCT FROM false

    OR (v_result ->> 'is_populated')::boolean
        IS DISTINCT FROM false

    OR (v_result ->> 'is_missing_required')::boolean
        IS DISTINCT FROM false

    OR (v_result ->> 'can_edit')::boolean
        IS DISTINCT FROM true

    OR (v_result ->> 'can_clear')::boolean
        IS DISTINCT FROM false

    OR (v_result ->> 'is_locked')::boolean
        IS DISTINCT FROM false

    OR v_result -> 'field_value'
        IS DISTINCT FROM 'null'::jsonb

    OR v_result -> 'value_id'
        IS DISTINCT FROM 'null'::jsonb

    OR v_result -> 'attachment'
        IS DISTINCT FROM 'null'::jsonb

    THEN
        RAISE EXCEPTION
            'TEST 07 FAIL: Empty field response';
    END IF;

    RAISE NOTICE 'TEST 07 PASS: Empty field response';


    -- ========================================================
    -- TEST 08: Physical value row removed
    -- ========================================================

    IF EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE id = v_original_value_id
    ) OR EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND field_definition_id = v_optional
          AND activity_id IS NULL
    ) THEN
        RAISE EXCEPTION
            'TEST 08 FAIL: Value row remains';
    END IF;

    RAISE NOTICE 'TEST 08 PASS: Value row removed';


    -- ========================================================
    -- TEST 09: Definition preservation
    -- ========================================================

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_definitions
        WHERE id = v_optional
          AND project_id = v_project
          AND field_key = 'optional_reference'
          AND is_active = true
          AND is_required = false
    ) THEN
        RAISE EXCEPTION
            'TEST 09 FAIL: Definition not preserved';
    END IF;

    RAISE NOTICE 'TEST 09 PASS: Definition preserved';


    -- ========================================================
    -- TEST 10: Refreshed snapshots
    -- ========================================================

    v_new_token := v_result ->> 'value_snapshot_token';

    IF v_new_token IS NULL
       OR v_new_token !~ '^[0-9a-f]{64}$'
       OR v_new_token = v_old_token

       OR v_result ->> 'snapshot_token'
          IS DISTINCT FROM v_new_token

       OR v_new_token IS DISTINCT FROM
          private.get_custom_field_value_snapshot(
              v_project,
              NULL,
              v_optional
          )

       OR v_result ->> 'definition_snapshot_token'
          IS NOT DISTINCT FROM v_definition_token

       OR v_result ->> 'definition_snapshot_token'
          IS DISTINCT FROM
          private.get_custom_field_definition_snapshot(
              v_project,
              v_optional
          )

    THEN
        RAISE EXCEPTION
            'TEST 10 FAIL: Refreshed snapshots';
    END IF;

    RAISE NOTICE 'TEST 10 PASS: Refreshed snapshots';


    -- ========================================================
    -- TEST 11: Removal Audit History
    -- ========================================================

    IF (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
          AND entity_type = 'custom_field'
          AND entity_id = v_original_value_id
          AND action_type = 'custom_field_updated'
          AND performed_by = v_pm
          AND reason =
              'Removal preliminary: project value removal'
          AND before_data ->> 'field_value' =
              'Original project reference'
          AND after_data IS NULL
    ) <> 1 THEN
        RAISE EXCEPTION
            'TEST 11 FAIL: Removal audit';
    END IF;

    RAISE NOTICE 'TEST 11 PASS: Removal Audit History';


    -- ========================================================
    -- TEST 12: Stale removal rejection
    -- ========================================================

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            NULL,
            v_optional,
            v_old_token,
            'Removal preliminary: stale removal'
        );

        RAISE EXCEPTION
            'TEST 12 FAIL: Stale token accepted';

    EXCEPTION
        WHEN SQLSTATE '40001' THEN NULL;

    END;

    RAISE NOTICE 'TEST 12 PASS: Stale token rejected';


    -- ========================================================
    -- TEST 13: Repeated removal no-op
    -- ========================================================

    SELECT count(*) INTO v_before_count
    FROM public.audit_logs
    WHERE project_id = v_project;

    v_result := public.remove_custom_field_value(
        v_project,
        NULL,
        v_optional,
        v_new_token,
        'Removal preliminary: repeated removal'
    );

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM false

    OR (v_result ->> 'changed')::boolean
        IS DISTINCT FROM false

    OR (v_result ->> 'has_value')::boolean
        IS DISTINCT FROM false

    OR v_result -> 'removed_value_id'
        IS DISTINCT FROM 'null'::jsonb

    OR v_result ->> 'value_snapshot_token'
        IS DISTINCT FROM v_new_token

    THEN
        RAISE EXCEPTION
            'TEST 13 FAIL: Repeated removal';
    END IF;

    RAISE NOTICE 'TEST 13 PASS: Repeated removal no-op';


    -- ========================================================
    -- TEST 14: No duplicate audit
    -- ========================================================

    SELECT count(*) INTO v_after_count
    FROM public.audit_logs
    WHERE project_id = v_project;

    IF v_before_count <> v_after_count
       OR EXISTS (
           SELECT 1
           FROM public.audit_logs
           WHERE project_id = v_project
             AND reason IN (
                 'Removal preliminary: stale removal',
                 'Removal preliminary: repeated removal'
             )
       )
    THEN
        RAISE EXCEPTION
            'TEST 14 FAIL: Unexpected audit';
    END IF;

    RAISE NOTICE 'TEST 14 PASS: No duplicate audit';


    -- ========================================================
    -- TEST 15: Recreate removed value
    -- ========================================================

    v_result := public.upsert_custom_field_value(
        v_project,
        NULL,
        v_optional,
        to_jsonb('Recreated project reference'::text),
        v_new_token,
        'Removal preliminary: value recreation'
    );

    v_new_value_id :=
        (v_result ->> 'value_id')::uuid;

    IF (v_result ->> 'created')::boolean
        IS DISTINCT FROM true

    OR (v_result ->> 'changed')::boolean
        IS DISTINCT FROM true

    OR v_new_value_id IS NULL

    OR v_new_value_id = v_original_value_id

    OR NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE id = v_new_value_id
          AND field_value =
              to_jsonb('Recreated project reference'::text)
    )
    THEN
        RAISE EXCEPTION
            'TEST 15 FAIL: Value recreation';
    END IF;

    RAISE NOTICE 'TEST 15 PASS: Value recreation';


    -- ========================================================
    -- TEST 16: Remove optional activity value
    -- ========================================================

    v_result := public.remove_custom_field_value(
        v_project,
        v_stage,
        v_optional,
        private.get_custom_field_value_snapshot(
            v_project,
            v_stage,
            v_optional
        ),
        'Removal preliminary: stage value removal'
    );

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM true

    OR EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND activity_id = v_stage
          AND field_definition_id = v_optional
    )
    THEN
        RAISE EXCEPTION
            'TEST 16 FAIL: Activity value removal';
    END IF;

    RAISE NOTICE 'TEST 16 PASS: Activity value removal';


    -- ========================================================
    -- TEST 17: Independent nested values
    -- ========================================================

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND activity_id = v_child
          AND field_definition_id = v_optional
          AND field_value =
              to_jsonb('Original child reference'::text)
    )
    OR NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE id = v_new_value_id
          AND field_value =
              to_jsonb('Recreated project reference'::text)
    )
    THEN
        RAISE EXCEPTION
            'TEST 17 FAIL: Independent values';
    END IF;

    RAISE NOTICE 'TEST 17 PASS: Independent nested values';


    -- ========================================================
    -- TEST 18: Required value removal rejected
    -- ========================================================

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            NULL,
            v_required,
            private.get_custom_field_value_snapshot(
                v_project,
                NULL,
                v_required
            ),
            'Removal preliminary: required removal'
        );

        RAISE EXCEPTION
            'TEST 18 FAIL: Required value removed';

    EXCEPTION
        WHEN SQLSTATE '23514' THEN NULL;

    END;

    RAISE NOTICE 'TEST 18 PASS: Required value protected';


    -- ========================================================
    -- TEST 19: Locked planned date removal rejected
    -- ========================================================

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            v_child,
            v_planned,
            private.get_custom_field_value_snapshot(
                v_project,
                v_child,
                v_planned
            ),
            'Removal preliminary: locked date removal'
        );

        RAISE EXCEPTION
            'TEST 19 FAIL: Locked planned date removed';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;

    END;

    RAISE NOTICE 'TEST 19 PASS: Locked planned date protected';


    -- ========================================================
    -- TEST 20: Missing removal reason rejected
    -- ========================================================

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            v_child,
            v_optional,
            private.get_custom_field_value_snapshot(
                v_project,
                v_child,
                v_optional
            ),
            NULL
        );

        RAISE EXCEPTION
            'TEST 20 FAIL: Missing reason accepted';

    EXCEPTION
        WHEN SQLSTATE '22023' THEN NULL;

    END;

    RAISE NOTICE 'TEST 20 PASS: Missing reason rejected';


    -- ========================================================
    -- TEST 21: Whitespace removal reason rejected
    -- ========================================================

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            v_child,
            v_optional,
            private.get_custom_field_value_snapshot(
                v_project,
                v_child,
                v_optional
            ),
            '     '
        );

        RAISE EXCEPTION
            'TEST 21 FAIL: Blank reason accepted';

    EXCEPTION
        WHEN SQLSTATE '22023' THEN NULL;

    END;

    RAISE NOTICE 'TEST 21 PASS: Blank reason rejected';


    -- ========================================================
    -- TEST 22: Direct required value deletion protection
    -- ========================================================

    BEGIN

        DELETE FROM public.custom_field_values
        WHERE project_id = v_project
          AND field_definition_id = v_required
          AND activity_id IS NULL;

        RAISE EXCEPTION
            'TEST 22 FAIL: Direct required deletion accepted';

    EXCEPTION
        WHEN SQLSTATE '23514' THEN NULL;

    END;

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND field_definition_id = v_required
          AND activity_id IS NULL
          AND field_value =
              to_jsonb('Required project reference'::text)
    ) THEN
        RAISE EXCEPTION
            'TEST 22 FAIL: Required value missing';
    END IF;

    RAISE NOTICE 'TEST 22 PASS: Required deletion trigger';


    -- ========================================================
    -- TEST 23: Direct locked value deletion protection
    -- ========================================================

    BEGIN

        DELETE FROM public.custom_field_values
        WHERE project_id = v_project
          AND field_definition_id = v_planned
          AND activity_id = v_child;

        RAISE EXCEPTION
            'TEST 23 FAIL: Direct locked deletion accepted';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;

    END;

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND field_definition_id = v_planned
          AND activity_id = v_child
          AND is_locked = true
          AND field_value = to_jsonb(v_today + 20)
    ) THEN
        RAISE EXCEPTION
            'TEST 23 FAIL: Locked value missing';
    END IF;

    RAISE NOTICE 'TEST 23 PASS: Locked deletion trigger';


    -- ========================================================
    -- TEST 24: TET read-only retrieval
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_tet::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_tet,
            'role', 'authenticated'
        )::text,
        true
    );

    IF auth.uid() IS DISTINCT FROM v_tet THEN
        RAISE EXCEPTION
            'TEST 24 FAIL: TET identity';
    END IF;

    v_result := public.get_custom_field_values(
        v_project,
        v_child
    );

    IF (v_result ->> 'can_manage_fields')::boolean
        IS DISTINCT FROM false

    OR jsonb_array_length(v_result -> 'fields')
        IS DISTINCT FROM 3

    OR EXISTS (
        SELECT 1
        FROM jsonb_array_elements(
            v_result -> 'fields'
        ) f
        WHERE f ->> 'can_clear' = 'true'
           OR f ->> 'can_edit' = 'true'
           OR f ->> 'snapshot_token' IS NOT NULL
    )
    THEN
        RAISE EXCEPTION
            'TEST 24 FAIL: TET retrieval permissions';
    END IF;

    RAISE NOTICE 'TEST 24 PASS: TET read-only retrieval';


    -- ========================================================
    -- TEST 25: TET removal rejected
    -- ========================================================

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            v_child,
            v_optional,
            private.get_custom_field_value_snapshot(
                v_project,
                v_child,
                v_optional
            ),
            'Removal preliminary: unauthorized removal'
        );

        RAISE EXCEPTION
            'TEST 25 FAIL: TET removal accepted';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;

    END;

    RAISE NOTICE 'TEST 25 PASS: TET removal rejected';


    -- Restore PM authentication.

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


    -- ========================================================
    -- TEST 26: Final required field completeness
    -- ========================================================

    PERFORM private.validate_required_custom_fields(
        v_project,
        NULL
    );

    IF (
        SELECT count(*)
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND field_definition_id = v_required
    ) <> 3

    OR (
        SELECT count(*)
        FROM public.custom_field_values
        WHERE project_id = v_project
    ) <> 6

    OR NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND activity_id = v_child
          AND field_definition_id = v_optional
          AND field_value =
              to_jsonb('Original child reference'::text)
    )

    OR EXISTS (
        SELECT 1
        FROM public.audit_logs
        WHERE project_id = v_project
          AND reason IN (
              'Removal preliminary: required removal',
              'Removal preliminary: locked date removal',
              'Removal preliminary: unauthorized removal'
          )
    )

    THEN
        RAISE EXCEPTION
            'TEST 26 FAIL: Final value integrity';
    END IF;

    RAISE NOTICE 'TEST 26 PASS: Final required completeness';


    -- ========================================================
    -- TEST 27: Original baseline preservation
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

    THEN
        RAISE EXCEPTION
            'TEST 27 FAIL: Original baselines';
    END IF;

    RAISE NOTICE 'TEST 27 PASS: Original baselines';


    RAISE NOTICE '========================================';
    RAISE NOTICE 'ALL 27 PRELIMINARY TEST GROUPS PASSED';
    RAISE NOTICE 'OPTIONAL VALUE REMOVAL VERIFIED';
    RAISE NOTICE 'REQUIRED AND LOCKED VALUES PROTECTED';
    RAISE NOTICE 'ROLLING BACK ALL TEST RECORDS';
    RAISE NOTICE '========================================';

END;
$test$;

ROLLBACK;
