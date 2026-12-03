
BEGIN;

DO $regression$
DECLARE
    v_pm uuid;
    v_tet uuid;
    v_project uuid;
    v_stage uuid;
    v_child uuid;
    v_reference uuid;
    v_planned uuid;
    v_required uuid;
    v_file uuid;
    v_attachment uuid := gen_random_uuid();

    v_code text :=
        'CF-FINAL-' || gen_random_uuid()::text;

    v_today date := private.application_today();

    v_token text;
    v_old_token text;
    v_result jsonb;
    v_preview jsonb;
    v_before_count bigint;
    v_after_count bigint;
    v_updated_at timestamptz;
    v_delete_args text[];

BEGIN

    -- TEST 01: Test account availability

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


    -- TEST 02: PM authentication context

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
        RAISE EXCEPTION 'TEST 02 FAIL: PM identity';
    END IF;

    RAISE NOTICE 'TEST 02 PASS: PM identity';


    -- TEST 03: Atomic project creation

    v_project := public.create_project(
        jsonb_build_object(
            'project', jsonb_build_object(
                'project_code', v_code,
                'name', 'Final Functional Regression',
                'description', 'Transactional test fixture',
                'planned_start_date', v_today,
                'planned_completion_date', v_today + 90
            ),
            'team_members', jsonb_build_array(
                jsonb_build_object('user_id', v_tet)
            ),
            'custom_field_definitions',
                jsonb_build_array(
                    jsonb_build_object(
                        'field_key', 'reference',
                        'field_label', 'Reference',
                        'field_type', 'text',
                        'field_scope', 'both',
                        'is_required', true
                    ),
                    jsonb_build_object(
                        'field_key', 'inspection_date',
                        'field_label', 'Inspection Date',
                        'field_type', 'planned_date',
                        'field_scope', 'activity'
                    ),
                    jsonb_build_object(
                        'field_key', 'evidence',
                        'field_label', 'Evidence',
                        'field_type', 'file',
                        'field_scope', 'both'
                    )
                ),
            'custom_fields', jsonb_build_object(
                'reference', 'Initial project reference'
            ),
            'activities', jsonb_build_array(
                jsonb_build_object(
                    'name', 'Stage A',
                    'planned_completion_date',
                        v_today + 60,
                    'custom_fields',
                        jsonb_build_object(
                            'reference', 'Stage reference'
                        ),
                    'children', jsonb_build_array(
                        jsonb_build_object(
                            'name', 'Sub-part A.1',
                            'planned_completion_date',
                                v_today + 30,
                            'custom_fields',
                                jsonb_build_object(
                                    'reference',
                                        'Child reference',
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
        SELECT 1 FROM public.projects
        WHERE id = v_project
          AND project_manager_id = v_pm
          AND is_deleted = false
    ) THEN
        RAISE EXCEPTION 'TEST 03 FAIL: Project creation';
    END IF;

    RAISE NOTICE 'TEST 03 PASS: Atomic project creation';


    -- TEST 04: Nested activity hierarchy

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

    RAISE NOTICE 'TEST 04 PASS: Nested hierarchy';


    -- TEST 05: Team assignment

    IF NOT EXISTS (
        SELECT 1 FROM public.project_members
        WHERE project_id = v_project
          AND user_id = v_tet
          AND is_active = true
    ) THEN
        RAISE EXCEPTION 'TEST 05 FAIL: Team assignment';
    END IF;

    RAISE NOTICE 'TEST 05 PASS: Team assignment';


    -- TEST 06: Baseline creation

    IF (
        SELECT count(*)
        FROM public.planned_baselines
        WHERE project_id = v_project
    ) <> 4 THEN
        RAISE EXCEPTION 'TEST 06 FAIL: Baseline count';
    END IF;

    RAISE NOTICE 'TEST 06 PASS: Original baselines';


    -- TEST 07: Custom field initialization

    SELECT id INTO STRICT v_reference
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'reference';

    SELECT id INTO STRICT v_planned
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'inspection_date';

    SELECT id INTO STRICT v_file
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'evidence';

    IF (
        SELECT count(*)
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND field_definition_id = v_reference
    ) <> 3 THEN
        RAISE EXCEPTION 'TEST 07 FAIL: Initial values';
    END IF;

    RAISE NOTICE 'TEST 07 PASS: Initial custom fields';


    -- TEST 08: Initial required field completeness

    PERFORM private.validate_required_custom_fields(
        v_project, NULL
    );

    RAISE NOTICE 'TEST 08 PASS: Required completeness';


    -- TEST 09: Dynamic required field backfill

    v_result := public.create_custom_field_definition(
        v_project,
        jsonb_build_object(
            'field_key', 'approved',
            'field_label', 'Approved',
            'field_type', 'checkbox',
            'field_scope', 'both',
            'is_required', true
        ),
        jsonb_build_array(
            jsonb_build_object(
                'activity_id', NULL,
                'value', false
            ),
            jsonb_build_object(
                'activity_id', v_stage,
                'value', true
            ),
            jsonb_build_object(
                'activity_id', v_child,
                'value', false
            )
        ),
        private.get_custom_field_creation_snapshot(
            v_project
        ),
        'Final regression: required field backfill'
    );

    v_required := (v_result ->> 'definition_id')::uuid;

    IF (
        SELECT count(*)
        FROM public.custom_field_values
        WHERE field_definition_id = v_required
    ) <> 3 THEN
        RAISE EXCEPTION 'TEST 09 FAIL: Backfill count';
    END IF;

    RAISE NOTICE 'TEST 09 PASS: Required backfill';


    -- TEST 10: False is a valid required value

    PERFORM private.validate_required_custom_fields(
        v_project, v_required
    );

    IF (
        SELECT count(*)
        FROM public.custom_field_values
        WHERE field_definition_id = v_required
          AND field_value = 'false'::jsonb
    ) <> 2 THEN
        RAISE EXCEPTION 'TEST 10 FAIL: Boolean values';
    END IF;

    RAISE NOTICE 'TEST 10 PASS: Required false values';


    -- TEST 11: Incomplete required backfill rejected

    BEGIN
        PERFORM public.create_custom_field_definition(
            v_project,
            jsonb_build_object(
                'field_key', 'incomplete_required',
                'field_label', 'Incomplete Required',
                'field_type', 'text',
                'field_scope', 'both',
                'is_required', true
            ),
            '[]'::jsonb,
            private.get_custom_field_creation_snapshot(
                v_project
            ),
            'Final regression: rejected backfill'
        );

        RAISE EXCEPTION
            'TEST 11 FAIL: Incomplete backfill accepted';

    EXCEPTION
        WHEN SQLSTATE '22023'
          OR SQLSTATE '23514' THEN
            NULL;
    END;

    IF EXISTS (
        SELECT 1
        FROM public.custom_field_definitions
        WHERE project_id = v_project
          AND field_key = 'incomplete_required'
    ) THEN
        RAISE EXCEPTION 'TEST 11 FAIL: Partial definition';
    END IF;

    RAISE NOTICE 'TEST 11 PASS: Atomic backfill rejection';


    -- TEST 12: Definition editing

    v_result := public.update_custom_field_definition(
        v_project,
        v_reference,
        '{"field_label":"Updated Reference"}'::jsonb,
        private.get_custom_field_definition_snapshot(
            v_project, v_reference
        ),
        'Final regression: definition edit'
    );

    IF (v_result ->> 'changed')::boolean
        IS DISTINCT FROM true
    OR NOT EXISTS (
        SELECT 1 FROM public.custom_field_definitions
        WHERE id = v_reference
          AND field_label = 'Updated Reference'
    ) THEN
        RAISE EXCEPTION 'TEST 12 FAIL: Definition edit';
    END IF;

    RAISE NOTICE 'TEST 12 PASS: Definition editing';


    -- TEST 13: Definition identity protection

    BEGIN
        PERFORM public.update_custom_field_definition(
            v_project,
            v_reference,
            '{"field_key":"changed_key"}'::jsonb,
            private.get_custom_field_definition_snapshot(
                v_project, v_reference
            ),
            NULL
        );

        RAISE EXCEPTION
            'TEST 13 FAIL: Field key changed';

    EXCEPTION
        WHEN SQLSTATE '23514' THEN NULL;
    END;

    RAISE NOTICE 'TEST 13 PASS: Immutable field key';


    -- TEST 14: Existing value editing

    v_old_token :=
        private.get_custom_field_value_snapshot(
            v_project, NULL, v_reference
        );

    v_result := public.upsert_custom_field_value(
        v_project,
        NULL,
        v_reference,
        to_jsonb('Updated project reference'::text),
        v_old_token,
        'Final regression: reference update'
    );

    IF (v_result ->> 'changed')::boolean
        IS DISTINCT FROM true
    OR (v_result ->> 'created')::boolean
        IS DISTINCT FROM false
    OR v_result ->> 'field_value'
        IS DISTINCT FROM 'Updated project reference'
    THEN
        RAISE EXCEPTION 'TEST 14 FAIL: Value update';
    END IF;

    RAISE NOTICE 'TEST 14 PASS: Existing value editing';


    -- TEST 15: Nested values remain independent

    IF NOT EXISTS (
        SELECT 1 FROM public.custom_field_values
        WHERE project_id = v_project
          AND activity_id = v_child
          AND field_definition_id = v_reference
          AND field_value =
              to_jsonb('Child reference'::text)
    ) THEN
        RAISE EXCEPTION 'TEST 15 FAIL: Child value changed';
    END IF;

    RAISE NOTICE 'TEST 15 PASS: Nested value independence';


    -- TEST 16: Stale snapshot rejection

    BEGIN
        PERFORM public.upsert_custom_field_value(
            v_project,
            NULL,
            v_reference,
            to_jsonb('Stale overwrite'::text),
            v_old_token,
            'Final regression: stale overwrite'
        );

        RAISE EXCEPTION
            'TEST 16 FAIL: Stale token accepted';

    EXCEPTION
        WHEN SQLSTATE '40001' THEN NULL;
    END;

    RAISE NOTICE 'TEST 16 PASS: Stale snapshot rejected';


    -- TEST 17: Identical value is a no-op

    SELECT count(*) INTO v_before_count
    FROM public.audit_logs
    WHERE project_id = v_project;

    v_token := private.get_custom_field_value_snapshot(
        v_project, NULL, v_reference
    );

    v_result := public.upsert_custom_field_value(
        v_project,
        NULL,
        v_reference,
        to_jsonb('Updated project reference'::text),
        v_token,
        'Final regression: identical value'
    );

    SELECT count(*) INTO v_after_count
    FROM public.audit_logs
    WHERE project_id = v_project;

    IF (v_result ->> 'changed')::boolean
        IS DISTINCT FROM false
    OR v_before_count <> v_after_count
    OR private.get_custom_field_value_snapshot(
        v_project, NULL, v_reference
    ) IS DISTINCT FROM v_token
    THEN
        RAISE EXCEPTION 'TEST 17 FAIL: No-op behavior';
    END IF;

    RAISE NOTICE 'TEST 17 PASS: No-op behavior';


    -- TEST 18: Required blank value rejection

    BEGIN
        PERFORM public.upsert_custom_field_value(
            v_project,
            NULL,
            v_reference,
            to_jsonb('   '::text),
            private.get_custom_field_value_snapshot(
                v_project, NULL, v_reference
            ),
            NULL
        );

        RAISE EXCEPTION
            'TEST 18 FAIL: Blank required value accepted';

    EXCEPTION
        WHEN SQLSTATE '22023'
          OR SQLSTATE '23514' THEN NULL;
    END;

    RAISE NOTICE 'TEST 18 PASS: Required value protection';


    -- TEST 19: Planned date locked on initial save

    IF NOT EXISTS (
        SELECT 1 FROM public.custom_field_values
        WHERE field_definition_id = v_planned
          AND activity_id = v_child
          AND is_locked = true
          AND locked_at IS NOT NULL
          AND locked_by = v_pm
          AND field_value = to_jsonb(v_today + 20)
    ) THEN
        RAISE EXCEPTION 'TEST 19 FAIL: Planned date lock';
    END IF;

    RAISE NOTICE 'TEST 19 PASS: Planned date locked';


    -- TEST 20: Planned date mutation rejected

    BEGIN
        PERFORM public.upsert_custom_field_value(
            v_project,
            v_child,
            v_planned,
            to_jsonb(v_today + 21),
            private.get_custom_field_value_snapshot(
                v_project, v_child, v_planned
            ),
            NULL
        );

        RAISE EXCEPTION
            'TEST 20 FAIL: Planned date changed';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;
    END;

    RAISE NOTICE 'TEST 20 PASS: Planned date immutability';


    -- TEST 21: Attachment metadata fixture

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
        v_child,
        'regression-evidence.pdf',
        'project-attachments',
        v_project::text || '/activities/' ||
            v_child::text || '/' || v_attachment::text,
        'application/pdf',
        1024,
        v_pm
    );

    RAISE NOTICE 'TEST 21 PASS: Attachment metadata';


    -- TEST 22: File value creation and normalization

    v_result := public.upsert_custom_field_value(
        v_project,
        v_child,
        v_file,
        to_jsonb(upper(v_attachment::text)),
        private.get_custom_field_value_snapshot(
            v_project, v_child, v_file
        ),
        'Final regression: attachment value'
    );

    IF (v_result ->> 'created')::boolean
        IS DISTINCT FROM true
    OR v_result ->> 'field_value'
        IS DISTINCT FROM v_attachment::text
    OR NOT EXISTS (
        SELECT 1 FROM public.custom_field_values
        WHERE field_definition_id = v_file
          AND activity_id = v_child
          AND field_value = to_jsonb(v_attachment::text)
    ) THEN
        RAISE EXCEPTION 'TEST 22 FAIL: UUID normalization';
    END IF;

    RAISE NOTICE 'TEST 22 PASS: Canonical attachment UUID';


    -- TEST 23: Equivalent UUID representation is a no-op

    v_token := private.get_custom_field_value_snapshot(
        v_project, v_child, v_file
    );

    v_result := public.upsert_custom_field_value(
        v_project,
        v_child,
        v_file,
        to_jsonb(
            replace(v_attachment::text, '-', '')
        ),
        v_token,
        NULL
    );

    IF (v_result ->> 'changed')::boolean
        IS DISTINCT FROM false
    OR private.get_custom_field_value_snapshot(
        v_project, v_child, v_file
    ) IS DISTINCT FROM v_token
    THEN
        RAISE EXCEPTION 'TEST 23 FAIL: UUID no-op';
    END IF;

    RAISE NOTICE 'TEST 23 PASS: Equivalent UUID no-op';


    -- TEST 24: Attachment ownership protection

    BEGIN
        PERFORM public.upsert_custom_field_value(
            v_project,
            v_stage,
            v_file,
            to_jsonb(v_attachment::text),
            private.get_custom_field_value_snapshot(
                v_project, v_stage, v_file
            ),
            NULL
        );

        RAISE EXCEPTION
            'TEST 24 FAIL: Wrong activity attachment accepted';

    EXCEPTION
        WHEN SQLSTATE '22023'
          OR SQLSTATE '23514' THEN NULL;
    END;

    RAISE NOTICE 'TEST 24 PASS: Attachment ownership';


    -- TEST 25: PM retrieval permissions

    v_result := public.get_custom_field_values(
        v_project, v_child
    );

    IF (v_result ->> 'can_manage_fields')::boolean
        IS DISTINCT FROM true
    OR NOT EXISTS (
        SELECT 1
        FROM jsonb_array_elements(
            v_result -> 'fields'
        ) f
        WHERE f ->> 'definition_id' = v_file::text
          AND f ->> 'snapshot_token' IS NOT NULL
          AND f -> 'attachment' ->> 'is_available' = 'true'
    ) THEN
        RAISE EXCEPTION 'TEST 25 FAIL: PM retrieval';
    END IF;

    RAISE NOTICE 'TEST 25 PASS: PM retrieval';


    -- TEST 26: TET authentication context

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
        RAISE EXCEPTION 'TEST 26 FAIL: TET identity';
    END IF;

    RAISE NOTICE 'TEST 26 PASS: TET identity';


    -- TEST 27: TET read-only retrieval

    v_result := public.get_custom_field_values(
        v_project, v_child
    );

    IF (v_result ->> 'can_manage_fields')::boolean
        IS DISTINCT FROM false
    OR jsonb_array_length(v_result -> 'fields') <> 4
    OR EXISTS (
        SELECT 1
        FROM jsonb_array_elements(
            v_result -> 'fields'
        ) f
        WHERE f ->> 'snapshot_token' IS NOT NULL
           OR f ->> 'can_edit' = 'true'
           OR f ->> 'can_clear' = 'true'
    ) THEN
        RAISE EXCEPTION 'TEST 27 FAIL: TET permissions';
    END IF;

    RAISE NOTICE 'TEST 27 PASS: TET read-only access';


    -- TEST 28: TET mutation rejected

    BEGIN
        PERFORM public.upsert_custom_field_value(
            v_project,
            NULL,
            v_reference,
            to_jsonb('Unauthorized update'::text),
            private.get_custom_field_value_snapshot(
                v_project, NULL, v_reference
            ),
            NULL
        );

        RAISE EXCEPTION
            'TEST 28 FAIL: TET mutation accepted';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;
    END;

    RAISE NOTICE 'TEST 28 PASS: TET mutation rejected';


    -- Restore PM identity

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


    -- TEST 29: Successful mutation Audit History

    IF (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
          AND reason =
              'Final regression: reference update'
          AND performed_by = v_pm
          AND before_data ->> 'field_value' =
              'Initial project reference'
          AND after_data ->> 'field_value' =
              'Updated project reference'
    ) <> 1 THEN
        RAISE EXCEPTION 'TEST 29 FAIL: Mutation audit';
    END IF;

    RAISE NOTICE 'TEST 29 PASS: Mutation Audit History';


    -- TEST 30: Rejected mutations leave no audit

    IF EXISTS (
        SELECT 1 FROM public.audit_logs
        WHERE project_id = v_project
          AND reason IN (
              'Final regression: stale overwrite',
              'Final regression: identical value',
              'Final regression: rejected backfill'
          )
    ) THEN
        RAISE EXCEPTION 'TEST 30 FAIL: Unexpected audit';
    END IF;

    RAISE NOTICE 'TEST 30 PASS: Rejected mutation integrity';


    -- TEST 31: Required completeness after mutations

    PERFORM private.validate_required_custom_fields(
        v_project, NULL
    );

    RAISE NOTICE 'TEST 31 PASS: Final required completeness';


    -- TEST 32: Original planned dates preserved

    IF NOT EXISTS (
        SELECT 1 FROM public.projects
        WHERE id = v_project
          AND planned_start_date = v_today
          AND planned_completion_date = v_today + 90
    )
    OR NOT EXISTS (
        SELECT 1 FROM public.activities
        WHERE id = v_child
          AND planned_completion_date = v_today + 30
    )
    OR NOT EXISTS (
        SELECT 1 FROM public.custom_field_values
        WHERE field_definition_id = v_planned
          AND activity_id = v_child
          AND field_value = to_jsonb(v_today + 20)
          AND is_locked = true
    ) THEN
        RAISE EXCEPTION 'TEST 32 FAIL: Planned dates';
    END IF;

    RAISE NOTICE 'TEST 32 PASS: Planned date preservation';


    -- TEST 33: Guarded deletion preview

    v_preview := public.preview_deletion(
        v_project, NULL
    );

    SELECT value INTO STRICT v_token
    FROM jsonb_each_text(v_preview)
    WHERE key LIKE '%token%'
      AND value ~ '^[0-9a-f]{64}$';

    SELECT updated_at INTO STRICT v_updated_at
    FROM public.projects
    WHERE id = v_project;

    RAISE NOTICE 'TEST 33 PASS: Deletion preview';


    -- TEST 34: Guarded cascading soft deletion
    -- Resolve the installed argument order.

    SELECT proargnames INTO STRICT v_delete_args
    FROM pg_proc
    WHERE oid =
        'public.delete_project(uuid,timestamptz,text,text)'
            ::regprocedure;

    IF v_delete_args[3] LIKE '%reason%'
       AND v_delete_args[4] LIKE '%token%'
    THEN
        PERFORM public.delete_project(
            v_project,
            v_updated_at,
            'Final regression: project deletion',
            v_token
        );

    ELSIF v_delete_args[3] LIKE '%token%'
       AND v_delete_args[4] LIKE '%reason%'
    THEN
        PERFORM public.delete_project(
            v_project,
            v_updated_at,
            v_token,
            'Final regression: project deletion'
        );

    ELSE
        RAISE EXCEPTION
            'TEST 34 FAIL: Unexpected deletion signature';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.projects
        WHERE id = v_project
          AND is_deleted = true
    )
    OR EXISTS (
        SELECT 1 FROM public.activities
        WHERE project_id = v_project
          AND is_deleted = false
    )
    OR EXISTS (
        SELECT 1 FROM public.attachments
        WHERE project_id = v_project
          AND is_deleted = false
    ) THEN
        RAISE EXCEPTION 'TEST 34 FAIL: Cascading deletion';
    END IF;

    RAISE NOTICE 'TEST 34 PASS: Cascading soft deletion';


    -- TEST 35: Historical custom fields preserved

    IF (
        SELECT count(*)
        FROM public.custom_field_definitions
        WHERE project_id = v_project
    ) <> 4
    OR (
        SELECT count(*)
        FROM public.custom_field_values
        WHERE project_id = v_project
    ) <> 8
    OR (
        SELECT count(*)
        FROM public.planned_baselines
        WHERE project_id = v_project
    ) <> 4
    THEN
        RAISE EXCEPTION 'TEST 35 FAIL: Historical records';
    END IF;

    RAISE NOTICE 'TEST 35 PASS: Historical preservation';


    -- TEST 36: Project deletion Audit History

    IF NOT EXISTS (
        SELECT 1 FROM public.audit_logs
        WHERE project_id = v_project
          AND action_type = 'project_deleted'
          AND performed_by = v_pm
          AND reason = 'Final regression: project deletion'
    ) THEN
        RAISE EXCEPTION 'TEST 36 FAIL: Deletion audit';
    END IF;

    RAISE NOTICE 'TEST 36 PASS: Deletion Audit History';


    RAISE NOTICE '========================================';
    RAISE NOTICE 'ALL 36 FUNCTIONAL REGRESSION GROUPS PASSED';
    RAISE NOTICE 'TRANSACTIONAL FUNCTIONAL REGRESSION PASSED';
    RAISE NOTICE 'ROLLING BACK ALL TEST RECORDS';
    RAISE NOTICE '========================================';

END;
$regression$;

ROLLBACK;
