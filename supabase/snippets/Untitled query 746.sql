
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_project uuid;
    v_activity uuid;
    v_definition uuid;

    v_project_value uuid;
    v_activity_value uuid;

    v_today date := private.application_today();

    v_updated_at timestamptz;

    v_project_token text;
    v_activity_token text;
    v_deletion_token text;

    v_preview jsonb;
    v_result jsonb;

    v_arguments text;

    v_case record;
    v_test integer := 25;

    v_blocked boolean;
    v_gap_count integer := 0;

    v_before_values jsonb;
    v_after_values jsonb;

    v_before_revisions jsonb;
    v_after_revisions jsonb;

    v_before_aggregate bigint;
    v_before_audits bigint;

    v_error_state text;
    v_error_message text;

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


    -- TEST 25: Create historical fixture.

    v_project := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code',
                    'CF-HISTORICAL-FINAL-' ||
                    gen_random_uuid()::text,
                'name', 'Historical Mutation Protection',
                'planned_start_date', v_today,
                'planned_completion_date', v_today + 90
            ),

            'custom_field_definitions',
                jsonb_build_array(
                    jsonb_build_object(
                        'field_key', 'reference',
                        'field_label', 'Reference',
                        'field_type', 'text',
                        'field_scope', 'both',
                        'is_required', false
                    )
                ),

            'custom_fields', jsonb_build_object(
                'reference', 'Historical project value'
            ),

            'activities', jsonb_build_array(
                jsonb_build_object(
                    'name', 'Historical Stage',
                    'planned_completion_date',
                        v_today + 60,

                    'custom_fields', jsonb_build_object(
                        'reference',
                        'Historical activity value'
                    )
                )
            )

        )
    );

    SELECT id, updated_at
    INTO STRICT v_activity, v_updated_at
    FROM public.activities
    WHERE project_id = v_project
      AND name = 'Historical Stage';

    SELECT id INTO STRICT v_definition
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'reference';

    SELECT id INTO STRICT v_project_value
    FROM public.custom_field_values
    WHERE project_id = v_project
      AND activity_id IS NULL
      AND field_definition_id = v_definition;

    SELECT id INTO STRICT v_activity_value
    FROM public.custom_field_values
    WHERE project_id = v_project
      AND activity_id = v_activity
      AND field_definition_id = v_definition;

    v_project_token :=
        private.get_custom_field_value_snapshot(
            v_project, NULL, v_definition
        );

    v_activity_token :=
        private.get_custom_field_value_snapshot(
            v_project, v_activity, v_definition
        );

    RAISE NOTICE 'TEST 25 PASS: Historical fixture';


    -- TEST 26: Soft-delete the activity.

    v_preview := public.preview_deletion(
        v_project, v_activity
    );

    v_deletion_token := coalesce(
        v_preview ->> 'snapshot_token',
        v_preview ->> 'token',
        v_preview ->> 'deletion_snapshot_token'
    );

    IF v_deletion_token IS NULL THEN
        RAISE EXCEPTION 'Activity deletion token missing';
    END IF;

    SELECT pg_get_function_arguments(p.oid)
    INTO STRICT v_arguments
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'delete_activity'
      AND p.pronargs = 5;

    IF strpos(v_arguments, 'p_reason') = 0
       OR strpos(
           v_arguments,
           'p_expected_snapshot_token'
       ) = 0
    THEN
        RAISE EXCEPTION
            'Inspect deletion signature: %',
            v_arguments;
    END IF;

    IF strpos(v_arguments, 'p_reason')
       <
       strpos(v_arguments, 'p_expected_snapshot_token')
    THEN

        v_result := public.delete_activity(
            v_project,
            v_activity,
            v_updated_at,
            'Historical isolation: activity deletion',
            v_deletion_token
        );

    ELSE

        v_result := public.delete_activity(
            v_project,
            v_activity,
            v_updated_at,
            v_deletion_token,
            'Historical isolation: activity deletion'
        );

    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.activities
        WHERE id = v_activity
          AND is_deleted = true
    ) THEN
        RAISE EXCEPTION 'TEST 26 FAIL';
    END IF;

    RAISE NOTICE 'TEST 26 PASS: Activity soft-deleted';


    -- Capture historical state.

    SELECT jsonb_agg(to_jsonb(v) ORDER BY v.id)
    INTO v_before_values
    FROM public.custom_field_values v
    WHERE project_id = v_project;

    SELECT jsonb_agg(
        to_jsonb(r)
        ORDER BY r.field_definition_id, r.activity_id
    )
    INTO v_before_revisions
    FROM private.custom_field_value_revisions r
    WHERE project_id = v_project;

    v_before_aggregate :=
        private.get_custom_field_definition_revision(
            v_project, v_definition
        );

    SELECT count(*) INTO v_before_audits
    FROM public.audit_logs
    WHERE project_id = v_project;


    -- TESTS 27–30: Deleted activity protection.

    v_test := 26;

    FOR v_case IN

        SELECT *
        FROM (
            VALUES

                ('Deleted activity RPC removal', 1),
                ('Deleted activity RPC update', 2),
                ('Deleted activity direct removal', 3),
                ('Deleted activity direct update', 4)

        ) AS cases(test_name, operation)

    LOOP

        v_test := v_test + 1;
        v_blocked := false;

        BEGIN

            CASE v_case.operation

                WHEN 1 THEN

                    PERFORM public.remove_custom_field_value(
                        v_project,
                        v_activity,
                        v_definition,
                        v_activity_token,
                        'Historical isolation: blocked mutation'
                    );

                WHEN 2 THEN

                    PERFORM public.upsert_custom_field_value(
                        v_project,
                        v_activity,
                        v_definition,
                        to_jsonb('Invalid historical update'::text),
                        v_activity_token,
                        'Historical isolation: blocked mutation'
                    );

                WHEN 3 THEN

                    DELETE FROM public.custom_field_values
                    WHERE id = v_activity_value;

                    IF NOT FOUND THEN
                        RAISE EXCEPTION
                            'Historical value unexpectedly absent';
                    END IF;

                WHEN 4 THEN

                    UPDATE public.custom_field_values
                    SET
                        field_value =
                            to_jsonb('Invalid historical update'::text),
                        updated_by = v_pm
                    WHERE id = v_activity_value;

                    IF NOT FOUND THEN
                        RAISE EXCEPTION
                            'Historical value unexpectedly absent';
                    END IF;

            END CASE;

            RAISE EXCEPTION
                USING
                    ERRCODE = 'P9001',
                    MESSAGE = 'Intentional diagnostic rollback';

        EXCEPTION

            WHEN SQLSTATE 'P9001' THEN
                v_blocked := false;

            WHEN SQLSTATE '42501'
              OR SQLSTATE '22023'
              OR SQLSTATE '23514'
              OR SQLSTATE 'P0002' THEN

                v_blocked := true;

                GET STACKED DIAGNOSTICS
                    v_error_state = RETURNED_SQLSTATE,
                    v_error_message = MESSAGE_TEXT;

        END;

        IF v_blocked THEN

            RAISE NOTICE
                'TEST % PASS: % [%] %',
                v_test,
                v_case.test_name,
                v_error_state,
                v_error_message;

        ELSE

            v_gap_count := v_gap_count + 1;

            RAISE NOTICE
                'TEST % GAP: %',
                v_test,
                v_case.test_name;

        END IF;

    END LOOP;


    -- TEST 31: Activity diagnostics preserved all data.

    SELECT jsonb_agg(to_jsonb(v) ORDER BY v.id)
    INTO v_after_values
    FROM public.custom_field_values v
    WHERE project_id = v_project;

    SELECT jsonb_agg(
        to_jsonb(r)
        ORDER BY r.field_definition_id, r.activity_id
    )
    INTO v_after_revisions
    FROM private.custom_field_value_revisions r
    WHERE project_id = v_project;

    IF v_after_values IS DISTINCT FROM v_before_values

    OR v_after_revisions
        IS DISTINCT FROM v_before_revisions

    OR private.get_custom_field_definition_revision(
        v_project, v_definition
    ) <> v_before_aggregate

    OR (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
    ) <> v_before_audits

    THEN
        RAISE EXCEPTION 'TEST 31 FAIL';
    END IF;

    RAISE NOTICE 'TEST 31 PASS: Historical state preserved';


    -- TEST 32: Soft-delete the entire project.

    SELECT updated_at INTO STRICT v_updated_at
    FROM public.projects
    WHERE id = v_project;

    v_preview := public.preview_deletion(
        v_project, NULL
    );

    v_deletion_token := coalesce(
        v_preview ->> 'snapshot_token',
        v_preview ->> 'token',
        v_preview ->> 'deletion_snapshot_token'
    );

    IF v_deletion_token IS NULL THEN
        RAISE EXCEPTION 'Project deletion token missing';
    END IF;

    SELECT pg_get_function_arguments(p.oid)
    INTO STRICT v_arguments
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'delete_project'
      AND p.pronargs = 4;

    IF strpos(v_arguments, 'p_reason') = 0
       OR strpos(
           v_arguments,
           'p_expected_snapshot_token'
       ) = 0
    THEN
        RAISE EXCEPTION
            'Inspect project deletion signature: %',
            v_arguments;
    END IF;

    IF strpos(v_arguments, 'p_reason')
       <
       strpos(v_arguments, 'p_expected_snapshot_token')
    THEN

        v_result := public.delete_project(
            v_project,
            v_updated_at,
            'Historical isolation: project deletion',
            v_deletion_token
        );

    ELSE

        v_result := public.delete_project(
            v_project,
            v_updated_at,
            v_deletion_token,
            'Historical isolation: project deletion'
        );

    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.projects
        WHERE id = v_project
          AND is_deleted = true
    ) THEN
        RAISE EXCEPTION 'TEST 32 FAIL';
    END IF;

    RAISE NOTICE 'TEST 32 PASS: Project soft-deleted';


    -- Capture post-deletion audit count.

    SELECT count(*) INTO v_before_audits
    FROM public.audit_logs
    WHERE project_id = v_project;


    -- TESTS 33–36: Deleted project protection.

    v_test := 32;

    FOR v_case IN

        SELECT *
        FROM (
            VALUES

                ('Deleted project RPC removal', 1),
                ('Deleted project RPC update', 2),
                ('Deleted project direct removal', 3),
                ('Deleted project direct update', 4)

        ) AS cases(test_name, operation)

    LOOP

        v_test := v_test + 1;
        v_blocked := false;

        BEGIN

            CASE v_case.operation

                WHEN 1 THEN

                    PERFORM public.remove_custom_field_value(
                        v_project,
                        NULL,
                        v_definition,
                        v_project_token,
                        'Historical isolation: blocked mutation'
                    );

                WHEN 2 THEN

                    PERFORM public.upsert_custom_field_value(
                        v_project,
                        NULL,
                        v_definition,
                        to_jsonb('Invalid project update'::text),
                        v_project_token,
                        'Historical isolation: blocked mutation'
                    );

                WHEN 3 THEN

                    DELETE FROM public.custom_field_values
                    WHERE id = v_project_value;

                    IF NOT FOUND THEN
                        RAISE EXCEPTION
                            'Historical project value absent';
                    END IF;

                WHEN 4 THEN

                    UPDATE public.custom_field_values
                    SET
                        field_value =
                            to_jsonb('Invalid project update'::text),
                        updated_by = v_pm
                    WHERE id = v_project_value;

                    IF NOT FOUND THEN
                        RAISE EXCEPTION
                            'Historical project value absent';
                    END IF;

            END CASE;

            RAISE EXCEPTION
                USING
                    ERRCODE = 'P9001',
                    MESSAGE = 'Intentional diagnostic rollback';

        EXCEPTION

            WHEN SQLSTATE 'P9001' THEN
                v_blocked := false;

            WHEN SQLSTATE '42501'
              OR SQLSTATE '22023'
              OR SQLSTATE '23514'
              OR SQLSTATE 'P0002' THEN

                v_blocked := true;

                GET STACKED DIAGNOSTICS
                    v_error_state = RETURNED_SQLSTATE,
                    v_error_message = MESSAGE_TEXT;

        END;

        IF v_blocked THEN

            RAISE NOTICE
                'TEST % PASS: % [%] %',
                v_test,
                v_case.test_name,
                v_error_state,
                v_error_message;

        ELSE

            v_gap_count := v_gap_count + 1;

            RAISE NOTICE
                'TEST % GAP: %',
                v_test,
                v_case.test_name;

        END IF;

    END LOOP;


    -- TEST 37: Final historical integrity.

    SELECT jsonb_agg(to_jsonb(v) ORDER BY v.id)
    INTO v_after_values
    FROM public.custom_field_values v
    WHERE project_id = v_project;

    SELECT jsonb_agg(
        to_jsonb(r)
        ORDER BY r.field_definition_id, r.activity_id
    )
    INTO v_after_revisions
    FROM private.custom_field_value_revisions r
    WHERE project_id = v_project;

    IF v_after_values IS DISTINCT FROM v_before_values

    OR v_after_revisions
        IS DISTINCT FROM v_before_revisions

    OR private.get_custom_field_definition_revision(
        v_project, v_definition
    ) <> v_before_aggregate

    OR (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
    ) <> v_before_audits

    OR (
        SELECT count(*)
        FROM public.planned_baselines
        WHERE project_id = v_project
    ) <> 3

    THEN
        RAISE EXCEPTION 'TEST 37 FAIL';
    END IF;

    RAISE NOTICE 'TEST 37 PASS: Historical integrity';


    RAISE NOTICE '======================================';

    RAISE NOTICE
        'HISTORICAL_PROTECTION_GAPS = %',
        v_gap_count;

    IF v_gap_count = 0 THEN

        RAISE NOTICE
            'ALL 13 HISTORICAL PROTECTION TESTS PASSED';

    ELSE

        RAISE NOTICE
            'HISTORICAL PROTECTION HARDENING REQUIRED';

    END IF;

    RAISE NOTICE 'ALL DIAGNOSTIC MUTATIONS ROLLED BACK';
    RAISE NOTICE '======================================';

END;
$test$;

ROLLBACK;
