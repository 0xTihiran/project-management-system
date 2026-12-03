
BEGIN TRANSACTION READ ONLY;

DO $regression$
DECLARE
    v_signature text;
    v_function oid;
    v_project record;
    v_count bigint;
    v_checked integer := 0;
BEGIN

    -- TEST 01: Migration count

    SELECT count(*)
    INTO v_count
    FROM supabase_migrations.schema_migrations;

    IF v_count <> 48 THEN
        RAISE EXCEPTION
            'TEST 01 FAIL: Expected 47 migrations, found %',
            v_count;
    END IF;

    RAISE NOTICE 'TEST 01 PASS: Migration count';


    -- TEST 02: Core table availability

    FOREACH v_signature IN ARRAY ARRAY[
        'public.profiles',
        'public.projects',
        'public.activities',
        'public.project_members',
        'public.planned_baselines',
        'public.activity_dependencies',
        'public.project_reminder_settings',
        'public.notification_dismissals',
        'public.attachments',
        'public.custom_field_definitions',
        'public.custom_field_values',
        'public.user_preferences',
        'public.project_closure_details',
        'public.audit_logs'
    ]
    LOOP
        IF to_regclass(v_signature) IS NULL THEN
            RAISE EXCEPTION
                'TEST 02 FAIL: Missing table %',
                v_signature;
        END IF;
    END LOOP;

    RAISE NOTICE 'TEST 02 PASS: Core tables';


    -- TEST 03: Custom field mutation functions

    FOREACH v_signature IN ARRAY ARRAY[
        'public.create_custom_field_definition(uuid,jsonb,jsonb,text,text)',
        'public.update_custom_field_definition(uuid,uuid,jsonb,text,text)',
        'public.upsert_custom_field_value(uuid,uuid,uuid,jsonb,text,text)'
    ]
    LOOP
        IF to_regprocedure(v_signature) IS NULL THEN
            RAISE EXCEPTION
                'TEST 03 FAIL: Missing function %',
                v_signature;
        END IF;
    END LOOP;

    RAISE NOTICE 'TEST 03 PASS: Mutation functions';


    -- TEST 04: Custom field retrieval functions

    FOREACH v_signature IN ARRAY ARRAY[
        'public.get_custom_field_definitions(uuid,boolean)',
        'public.get_custom_field_values(uuid,uuid)',
        'public.get_custom_field_definition_details(uuid,uuid)'
    ]
    LOOP
        IF to_regprocedure(v_signature) IS NULL THEN
            RAISE EXCEPTION
                'TEST 04 FAIL: Missing function %',
                v_signature;
        END IF;
    END LOOP;

    RAISE NOTICE 'TEST 04 PASS: Retrieval functions';


    -- TEST 05: Snapshot functions

    FOREACH v_signature IN ARRAY ARRAY[
        'private.get_custom_field_creation_snapshot(uuid)',
        'private.get_custom_field_definition_snapshot(uuid,uuid)',
        'private.get_custom_field_value_snapshot(uuid,uuid,uuid)',
        'private.validate_custom_field_snapshot(text,text)'
    ]
    LOOP
        IF to_regprocedure(v_signature) IS NULL THEN
            RAISE EXCEPTION
                'TEST 05 FAIL: Missing function %',
                v_signature;
        END IF;
    END LOOP;

    RAISE NOTICE 'TEST 05 PASS: Snapshot functions';


    -- TEST 06: UUID normalization functions

    FOREACH v_signature IN ARRAY ARRAY[
        'private.normalize_custom_field_value(public.custom_field_type,jsonb)',
        'private.normalize_custom_field_value_record()'
    ]
    LOOP
        IF to_regprocedure(v_signature) IS NULL THEN
            RAISE EXCEPTION
                'TEST 06 FAIL: Missing function %',
                v_signature;
        END IF;
    END LOOP;

    RAISE NOTICE 'TEST 06 PASS: UUID normalization';


    -- TEST 07: Mutation RPC security

    FOREACH v_signature IN ARRAY ARRAY[
        'public.create_custom_field_definition(uuid,jsonb,jsonb,text,text)',
        'public.update_custom_field_definition(uuid,uuid,jsonb,text,text)',
        'public.upsert_custom_field_value(uuid,uuid,uuid,jsonb,text,text)'
    ]
    LOOP
        v_function := to_regprocedure(v_signature);

        IF NOT EXISTS (
            SELECT 1
            FROM pg_proc
            WHERE oid = v_function
              AND prosecdef = true
        ) THEN
            RAISE EXCEPTION
                'TEST 07 FAIL: SECURITY DEFINER missing: %',
                v_signature;
        END IF;
    END LOOP;

    RAISE NOTICE 'TEST 07 PASS: Mutation RPC security';


    -- TEST 08: Anonymous RPC access remains revoked

    FOREACH v_signature IN ARRAY ARRAY[
        'public.create_custom_field_definition(uuid,jsonb,jsonb,text,text)',
        'public.update_custom_field_definition(uuid,uuid,jsonb,text,text)',
        'public.upsert_custom_field_value(uuid,uuid,uuid,jsonb,text,text)',
        'public.get_custom_field_definitions(uuid,boolean)',
        'public.get_custom_field_values(uuid,uuid)',
        'public.get_custom_field_definition_details(uuid,uuid)'
    ]
    LOOP
        IF has_function_privilege(
            'anon',
            v_signature,
            'EXECUTE'
        ) THEN
            RAISE EXCEPTION
                'TEST 08 FAIL: Anonymous access: %',
                v_signature;
        END IF;
    END LOOP;

    RAISE NOTICE 'TEST 08 PASS: Anonymous access revoked';


    -- TEST 09: Authenticated grants remain deferred

    FOREACH v_signature IN ARRAY ARRAY[
        'public.create_custom_field_definition(uuid,jsonb,jsonb,text,text)',
        'public.update_custom_field_definition(uuid,uuid,jsonb,text,text)',
        'public.upsert_custom_field_value(uuid,uuid,uuid,jsonb,text,text)',
        'public.get_custom_field_definitions(uuid,boolean)',
        'public.get_custom_field_values(uuid,uuid)',
        'public.get_custom_field_definition_details(uuid,uuid)'
    ]
    LOOP
        IF has_function_privilege(
            'authenticated',
            v_signature,
            'EXECUTE'
        ) THEN
            RAISE EXCEPTION
                'TEST 09 FAIL: Premature RPC grant: %',
                v_signature;
        END IF;
    END LOOP;

    RAISE NOTICE 'TEST 09 PASS: RPC grants deferred';


    -- TEST 10: Private schema access

    IF has_schema_privilege(
        'anon', 'private', 'USAGE'
    ) OR has_schema_privilege(
        'authenticated', 'private', 'USAGE'
    ) THEN
        RAISE EXCEPTION
            'TEST 10 FAIL: Private schema exposed';
    END IF;

    RAISE NOTICE 'TEST 10 PASS: Private schema protected';


    -- TEST 11: Row-level security

    FOREACH v_signature IN ARRAY ARRAY[
        'public.projects',
        'public.activities',
        'public.custom_field_definitions',
        'public.custom_field_values',
        'public.attachments',
        'public.planned_baselines',
        'public.audit_logs'
    ]
    LOOP
        IF NOT EXISTS (
            SELECT 1
            FROM pg_class
            WHERE oid = to_regclass(v_signature)
              AND relrowsecurity = true
        ) THEN
            RAISE EXCEPTION
                'TEST 11 FAIL: RLS disabled: %',
                v_signature;
        END IF;
    END LOOP;

    RAISE NOTICE 'TEST 11 PASS: RLS enabled';


    -- TEST 12: Direct custom field write access

    FOREACH v_signature IN ARRAY ARRAY[
        'public.custom_field_definitions',
        'public.custom_field_values'
    ]
    LOOP
        IF has_table_privilege(
            'authenticated', v_signature, 'INSERT'
        ) OR has_table_privilege(
            'authenticated', v_signature, 'UPDATE'
        ) OR has_table_privilege(
            'authenticated', v_signature, 'DELETE'
        ) OR has_table_privilege(
            'authenticated', v_signature, 'TRUNCATE'
        ) THEN
            RAISE EXCEPTION
                'TEST 12 FAIL: Direct write access: %',
                v_signature;
        END IF;
    END LOOP;

    RAISE NOTICE 'TEST 12 PASS: Direct writes revoked';


    -- TEST 13: Normalization trigger

    IF NOT EXISTS (
        SELECT 1
        FROM pg_trigger
        WHERE tgrelid =
            'public.custom_field_values'::regclass
          AND tgname =
            'aa_normalize_custom_field_value'
          AND NOT tgisinternal
          AND tgenabled IN ('O', 'A')
    ) THEN
        RAISE EXCEPTION
            'TEST 13 FAIL: Normalization trigger missing';
    END IF;

    RAISE NOTICE 'TEST 13 PASS: Normalization trigger';


    -- TEST 14: Planned date protection trigger

    IF NOT EXISTS (
        SELECT 1
        FROM pg_trigger
        WHERE tgrelid =
            'public.custom_field_values'::regclass
          AND tgfoid =
            'private.protect_custom_field_value()'
                ::regprocedure
          AND tgenabled IN ('O', 'A')
    ) THEN
        RAISE EXCEPTION
            'TEST 14 FAIL: Value protection trigger missing';
    END IF;

    RAISE NOTICE 'TEST 14 PASS: Value protection trigger';


    -- TEST 15: Definition protection trigger

    IF NOT EXISTS (
        SELECT 1
        FROM pg_trigger
        WHERE tgrelid =
            'public.custom_field_definitions'::regclass
          AND tgfoid =
            'private.protect_custom_field_definition()'
                ::regprocedure
          AND tgenabled IN ('O', 'A')
    ) THEN
        RAISE EXCEPTION
            'TEST 15 FAIL: Definition protection missing';
    END IF;

    RAISE NOTICE 'TEST 15 PASS: Definition protection';


    -- TEST 16: Planned date lock integrity

    IF EXISTS (
        SELECT 1
        FROM public.custom_field_values v
        JOIN public.custom_field_definitions d
            ON d.id = v.field_definition_id
        WHERE d.field_type = 'planned_date'
          AND (
              v.is_locked IS DISTINCT FROM true
              OR v.locked_at IS NULL
              OR v.locked_by IS NULL
          )
    ) THEN
        RAISE EXCEPTION
            'TEST 16 FAIL: Invalid planned date lock';
    END IF;

    RAISE NOTICE 'TEST 16 PASS: Planned date locks';


    -- TEST 17: Ordinary fields must not be locked

    IF EXISTS (
        SELECT 1
        FROM public.custom_field_values v
        JOIN public.custom_field_definitions d
            ON d.id = v.field_definition_id
        WHERE d.field_type <> 'planned_date'
          AND (
              v.is_locked = true
              OR v.locked_at IS NOT NULL
              OR v.locked_by IS NOT NULL
          )
    ) THEN
        RAISE EXCEPTION
            'TEST 17 FAIL: Ordinary field incorrectly locked';
    END IF;

    RAISE NOTICE 'TEST 17 PASS: Ordinary field locks';


    -- TEST 18: Custom field project ownership

    IF EXISTS (
        SELECT 1
        FROM public.custom_field_values v
        JOIN public.custom_field_definitions d
            ON d.id = v.field_definition_id
        WHERE v.project_id <> d.project_id
    ) THEN
        RAISE EXCEPTION
            'TEST 18 FAIL: Cross-project field value';
    END IF;

    RAISE NOTICE 'TEST 18 PASS: Project ownership';


    -- TEST 19: Activity ownership

    IF EXISTS (
        SELECT 1
        FROM public.custom_field_values v
        JOIN public.activities a
            ON a.id = v.activity_id
        WHERE v.project_id <> a.project_id
    ) THEN
        RAISE EXCEPTION
            'TEST 19 FAIL: Cross-project activity value';
    END IF;

    RAISE NOTICE 'TEST 19 PASS: Activity ownership';


    -- TEST 20: Custom field scope integrity

    IF EXISTS (
        SELECT 1
        FROM public.custom_field_values v
        JOIN public.custom_field_definitions d
            ON d.id = v.field_definition_id
        WHERE
            (
                d.field_scope = 'project'
                AND v.activity_id IS NOT NULL
            )
            OR
            (
                d.field_scope = 'activity'
                AND v.activity_id IS NULL
            )
    ) THEN
        RAISE EXCEPTION
            'TEST 20 FAIL: Field scope mismatch';
    END IF;

    RAISE NOTICE 'TEST 20 PASS: Field scope';


    -- TEST 21: Duplicate custom field values

    IF EXISTS (
        SELECT 1
        FROM public.custom_field_values
        GROUP BY
            project_id,
            activity_id,
            field_definition_id
        HAVING count(*) > 1
    ) THEN
        RAISE EXCEPTION
            'TEST 21 FAIL: Duplicate custom field values';
    END IF;

    RAISE NOTICE 'TEST 21 PASS: Value uniqueness';


    -- TEST 22: Canonical file UUID storage

    IF EXISTS (
        SELECT 1
        FROM public.custom_field_values v
        JOIN public.custom_field_definitions d
            ON d.id = v.field_definition_id
        WHERE d.field_type = 'file'
          AND v.field_value IS DISTINCT FROM
              private.normalize_custom_field_value(
                  d.field_type,
                  v.field_value
              )
    ) THEN
        RAISE EXCEPTION
            'TEST 22 FAIL: Noncanonical attachment UUID';
    END IF;

    RAISE NOTICE 'TEST 22 PASS: Canonical attachment UUIDs';


    -- TEST 23: File attachment ownership

    IF EXISTS (
        SELECT 1
        FROM public.custom_field_values v
        JOIN public.custom_field_definitions d
            ON d.id = v.field_definition_id
        WHERE d.field_type = 'file'
          AND NOT EXISTS (
              SELECT 1
              FROM public.attachments a
              WHERE a.id =
                  (v.field_value #>> '{}')::uuid
                AND a.project_id = v.project_id
                AND a.activity_id IS NOT DISTINCT FROM
                    v.activity_id
          )
    ) THEN
        RAISE EXCEPTION
            'TEST 23 FAIL: Invalid attachment ownership';
    END IF;

    RAISE NOTICE 'TEST 23 PASS: Attachment ownership';


    -- TEST 24: Required field completeness

    FOR v_project IN
        SELECT id, name
        FROM public.projects
        WHERE is_deleted = false
    LOOP
        PERFORM private.validate_required_custom_fields(
            v_project.id,
            NULL
        );

        v_checked := v_checked + 1;
    END LOOP;

    RAISE NOTICE
        'TEST 24 PASS: Required fields checked across % active projects',
        v_checked;


    -- TEST 25: Saved typed values

    FOR v_project IN
        SELECT
            d.field_type,
            d.options,
            v.field_value
        FROM public.custom_field_values v
        JOIN public.custom_field_definitions d
            ON d.id = v.field_definition_id
    LOOP
        PERFORM private.validate_custom_field_input(
            v_project.field_type,
            v_project.field_value,
            v_project.options
        );
    END LOOP;

    RAISE NOTICE 'TEST 25 PASS: Saved value types';


    -- TEST 26: Original project baselines

    IF EXISTS (
        SELECT 1
        FROM public.projects p
        WHERE NOT EXISTS (
            SELECT 1
            FROM public.planned_baselines b
            WHERE b.project_id = p.id
              AND b.activity_id IS NULL
              AND b.date_type = 'planned_start'
              AND b.planned_date = p.planned_start_date
        )
        OR NOT EXISTS (
            SELECT 1
            FROM public.planned_baselines b
            WHERE b.project_id = p.id
              AND b.activity_id IS NULL
              AND b.date_type = 'planned_completion'
              AND b.planned_date =
                  p.planned_completion_date
        )
    ) THEN
        RAISE EXCEPTION
            'TEST 26 FAIL: Project baseline mismatch';
    END IF;

    RAISE NOTICE 'TEST 26 PASS: Project baselines';


    -- TEST 27: Original activity baselines

    IF EXISTS (
        SELECT 1
        FROM public.activities a
        WHERE NOT EXISTS (
            SELECT 1
            FROM public.planned_baselines b
            WHERE b.project_id = a.project_id
              AND b.activity_id = a.id
              AND b.date_type = 'planned_completion'
              AND b.planned_date =
                  a.planned_completion_date
        )
    ) THEN
        RAISE EXCEPTION
            'TEST 27 FAIL: Activity baseline mismatch';
    END IF;

    RAISE NOTICE 'TEST 27 PASS: Activity baselines';


    -- TEST 28: Concurrency fixture cleanup

    IF NOT EXISTS (
        SELECT 1
        FROM public.projects
        WHERE id =
            'e34ca469-2eda-4c14-90f5-990925a1c239'
                ::uuid
          AND is_deleted = true
          AND deleted_at IS NOT NULL
          AND deleted_by IS NOT NULL
    ) THEN
        RAISE EXCEPTION
            'TEST 28 FAIL: Fixture cleanup not verified';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.projects
        WHERE project_code = 'CF-CONCURRENCY-001'
          AND is_deleted = false
    ) THEN
        RAISE EXCEPTION
            'TEST 28 FAIL: Active concurrency fixture remains';
    END IF;

    RAISE NOTICE 'TEST 28 PASS: Fixture cleanup';


    -- TEST 29: Historical data preservation

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE project_id =
            'e34ca469-2eda-4c14-90f5-990925a1c239'
                ::uuid
          AND field_definition_id =
            'bf45141b-30ac-41c4-acaa-b9f1ff8612b2'
                ::uuid
    ) THEN
        RAISE EXCEPTION
            'TEST 29 FAIL: Historical field value missing';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.audit_logs
        WHERE project_id =
            'e34ca469-2eda-4c14-90f5-990925a1c239'
                ::uuid
          AND action_type = 'project_deleted'
    ) THEN
        RAISE EXCEPTION
            'TEST 29 FAIL: Project deletion audit missing';
    END IF;

    RAISE NOTICE 'TEST 29 PASS: Historical preservation';


    -- TEST 30: No remaining concurrency sessions

    IF EXISTS (
        SELECT 1
        FROM pg_stat_activity
        WHERE application_name IN (
            'pms_concurrency_A',
            'pms_concurrency_B',
            'pms_auto_A',
            'pms_auto_B',
            'pms_auto_observer'
        )
        AND pid <> pg_backend_pid()
    ) THEN
        RAISE EXCEPTION
            'TEST 30 FAIL: Concurrency sessions remain';
    END IF;

    RAISE NOTICE 'TEST 30 PASS: Session cleanup';


    RAISE NOTICE '========================================';
    RAISE NOTICE 'ALL 30 INTEGRITY REGRESSION GROUPS PASSED';
    RAISE NOTICE 'DATABASE INTEGRITY VERIFIED';
    RAISE NOTICE 'NO DATABASE RECORDS MODIFIED';
    RAISE NOTICE '========================================';

END;
$regression$;

ROLLBACK;
