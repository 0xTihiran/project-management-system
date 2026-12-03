
BEGIN;

DO $test$
DECLARE

    v_pm uuid;

    v_project_a uuid;
    v_project_b uuid;

    v_stage_a uuid;
    v_child_a uuid;
    v_stage_b uuid;

    v_both_a uuid;
    v_project_only_a uuid;
    v_activity_only_a uuid;
    v_inactive_a uuid;
    v_both_b uuid;

    v_today date := private.application_today();

    v_token_a text;
    v_token_b text;
    v_stage_token text;
    v_child_token text;
    v_inactive_token text;

    v_case record;
    v_result jsonb;

    v_before_values jsonb;
    v_after_values jsonb;

    v_before_revisions jsonb;
    v_after_revisions jsonb;

    v_before_aggregates jsonb;
    v_after_aggregates jsonb;

    v_before_audits bigint;

    v_projects uuid[];

    v_test integer := 0;
    v_blocked boolean;

    v_error_state text;
    v_error_message text;

BEGIN

    -- TEST 01: Authenticate active PM.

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

    IF auth.uid() IS DISTINCT FROM v_pm THEN
        RAISE EXCEPTION 'TEST 01 FAIL';
    END IF;

    RAISE NOTICE 'TEST 01 PASS: Authentication';


    -- TEST 02: Create Project A.

    v_project_a := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code',
                    'CF-ISOLATION-A-' ||
                    gen_random_uuid()::text,
                'name', 'Isolation Project A',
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
                    ),

                    jsonb_build_object(
                        'field_key', 'project_only',
                        'field_label', 'Project Only',
                        'field_type', 'text',
                        'field_scope', 'project',
                        'is_required', false
                    ),

                    jsonb_build_object(
                        'field_key', 'activity_only',
                        'field_label', 'Activity Only',
                        'field_type', 'text',
                        'field_scope', 'activity',
                        'is_required', false
                    ),

                    jsonb_build_object(
                        'field_key', 'inactive_reference',
                        'field_label', 'Inactive Reference',
                        'field_type', 'text',
                        'field_scope', 'project',
                        'is_required', false
                    )

                ),

            'custom_fields', jsonb_build_object(
                'reference', 'Project A reference',
                'project_only', 'Project-only value',
                'inactive_reference', 'Historical field value'
            ),

            'activities', jsonb_build_array(

                jsonb_build_object(
                    'name', 'Stage A',
                    'planned_completion_date',
                        v_today + 60,

                    'custom_fields', jsonb_build_object(
                        'reference', 'Stage A reference',
                        'activity_only', 'Activity-only value'
                    ),

                    'children', jsonb_build_array(
                        jsonb_build_object(
                            'name', 'Sub-part A.1',
                            'planned_completion_date',
                                v_today + 30,

                            'custom_fields',
                                jsonb_build_object(
                                    'reference',
                                    'Child A reference'
                                )
                        )
                    )
                )

            )

        )
    );

    RAISE NOTICE 'TEST 02 PASS: Project A created';


    -- TEST 03: Create independent Project B.

    v_project_b := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code',
                    'CF-ISOLATION-B-' ||
                    gen_random_uuid()::text,
                'name', 'Isolation Project B',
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
                'reference', 'Project B reference'
            ),

            'activities', jsonb_build_array(
                jsonb_build_object(
                    'name', 'Stage B',
                    'planned_completion_date',
                        v_today + 60,

                    'custom_fields', jsonb_build_object(
                        'reference', 'Stage B reference'
                    )
                )
            )

        )
    );

    v_projects := ARRAY[v_project_a, v_project_b];

    RAISE NOTICE 'TEST 03 PASS: Project B created';


    -- TEST 04: Resolve activities and definitions.

    SELECT id INTO STRICT v_stage_a
    FROM public.activities
    WHERE project_id = v_project_a
      AND name = 'Stage A';

    SELECT id INTO STRICT v_child_a
    FROM public.activities
    WHERE project_id = v_project_a
      AND parent_id = v_stage_a;

    SELECT id INTO STRICT v_stage_b
    FROM public.activities
    WHERE project_id = v_project_b
      AND name = 'Stage B';

    SELECT id INTO STRICT v_both_a
    FROM public.custom_field_definitions
    WHERE project_id = v_project_a
      AND field_key = 'reference';

    SELECT id INTO STRICT v_project_only_a
    FROM public.custom_field_definitions
    WHERE project_id = v_project_a
      AND field_key = 'project_only';

    SELECT id INTO STRICT v_activity_only_a
    FROM public.custom_field_definitions
    WHERE project_id = v_project_a
      AND field_key = 'activity_only';

    SELECT id INTO STRICT v_inactive_a
    FROM public.custom_field_definitions
    WHERE project_id = v_project_a
      AND field_key = 'inactive_reference';

    SELECT id INTO STRICT v_both_b
    FROM public.custom_field_definitions
    WHERE project_id = v_project_b
      AND field_key = 'reference';

    RAISE NOTICE 'TEST 04 PASS: Fixture identifiers resolved';


    -- TEST 05: Capture valid snapshots.

    v_token_a :=
        private.get_custom_field_value_snapshot(
            v_project_a, NULL, v_both_a
        );

    v_token_b :=
        private.get_custom_field_value_snapshot(
            v_project_b, NULL, v_both_b
        );

    v_stage_token :=
        private.get_custom_field_value_snapshot(
            v_project_a, v_stage_a, v_both_a
        );

    v_child_token :=
        private.get_custom_field_value_snapshot(
            v_project_a, v_child_a, v_both_a
        );

    v_inactive_token :=
        private.get_custom_field_value_snapshot(
            v_project_a, NULL, v_inactive_a
        );

    IF v_token_a IS NULL
       OR v_token_b IS NULL
       OR v_stage_token IS NULL
       OR v_child_token IS NULL
       OR v_inactive_token IS NULL
    THEN
        RAISE EXCEPTION 'TEST 05 FAIL';
    END IF;

    RAISE NOTICE 'TEST 05 PASS: Snapshots captured';


    -- TEST 06: Prepare inactive definition fixture.
    --
    -- Privileged fixture setup only.
    -- This is not the future deactivation RPC.

    UPDATE public.custom_field_definitions
    SET
        is_active = false,
        updated_by = v_pm
    WHERE id = v_inactive_a
      AND project_id = v_project_a;

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_definitions
        WHERE id = v_inactive_a
          AND is_active = false
    ) THEN
        RAISE EXCEPTION 'TEST 06 FAIL';
    END IF;

    RAISE NOTICE 'TEST 06 PASS: Inactive fixture prepared';


    -- Capture complete state before rejected mutations.

    SELECT jsonb_agg(to_jsonb(v) ORDER BY v.id)
    INTO v_before_values
    FROM public.custom_field_values v
    WHERE v.project_id = ANY(v_projects);

    SELECT jsonb_agg(
        to_jsonb(r)
        ORDER BY
            r.project_id,
            r.field_definition_id,
            r.activity_id
    )
    INTO v_before_revisions
    FROM private.custom_field_value_revisions r
    WHERE r.project_id = ANY(v_projects);

    SELECT jsonb_agg(
        to_jsonb(r)
        ORDER BY r.project_id, r.field_definition_id
    )
    INTO v_before_aggregates
    FROM private.custom_field_definition_revisions r
    WHERE r.project_id = ANY(v_projects);

    SELECT count(*) INTO v_before_audits
    FROM public.audit_logs
    WHERE project_id = ANY(v_projects);


    -- TESTS 07–16: Invalid removal targets.

    v_test := 6;

    FOR v_case IN

        SELECT *
        FROM (

            VALUES

                (
                    'Cross-project definition A to B',
                    v_project_a,
                    NULL::uuid,
                    v_both_b,
                    v_token_b
                ),

                (
                    'Cross-project definition B to A',
                    v_project_b,
                    NULL::uuid,
                    v_both_a,
                    v_token_a
                ),

                (
                    'Cross-project activity',
                    v_project_a,
                    v_stage_b,
                    v_both_a,
                    v_stage_token
                ),

                (
                    'Cross-project nested activity',
                    v_project_b,
                    v_child_a,
                    v_both_b,
                    v_child_token
                ),

                (
                    'Project-only field on activity',
                    v_project_a,
                    v_stage_a,
                    v_project_only_a,
                    v_stage_token
                ),

                (
                    'Activity-only field on project',
                    v_project_a,
                    NULL::uuid,
                    v_activity_only_a,
                    v_token_a
                ),

                (
                    'Nonexistent definition',
                    v_project_a,
                    NULL::uuid,
                    gen_random_uuid(),
                    v_token_a
                ),

                (
                    'Nonexistent activity',
                    v_project_a,
                    gen_random_uuid(),
                    v_both_a,
                    v_stage_token
                ),

                (
                    'Nonexistent project',
                    gen_random_uuid(),
                    NULL::uuid,
                    v_both_a,
                    v_token_a
                ),

                (
                    'Inactive definition',
                    v_project_a,
                    NULL::uuid,
                    v_inactive_a,
                    v_inactive_token
                )

        ) AS cases(
            test_name,
            project_id,
            activity_id,
            definition_id,
            snapshot_token
        )

    LOOP

        v_test := v_test + 1;
        v_blocked := false;

        BEGIN

            PERFORM public.remove_custom_field_value(
                v_case.project_id,
                v_case.activity_id,
                v_case.definition_id,
                v_case.snapshot_token,
                'Isolation testing: invalid target'
            );

            -- Force rollback if an invalid call succeeds.

            RAISE EXCEPTION
                USING
                    ERRCODE = 'P9001',
                    MESSAGE = 'Invalid removal accepted';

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

        IF NOT v_blocked THEN

            RAISE EXCEPTION
                'TEST % FAIL: %',
                v_test,
                v_case.test_name;

        END IF;

        RAISE NOTICE
            'TEST % PASS: % rejected [%] %',
            v_test,
            v_case.test_name,
            v_error_state,
            v_error_message;

    END LOOP;


    -- TEST 17: Direct inactive value removal rejected.

    BEGIN

        DELETE FROM public.custom_field_values
        WHERE project_id = v_project_a
          AND field_definition_id = v_inactive_a;

        RAISE EXCEPTION 'TEST 17 FAIL';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;
    END;

    RAISE NOTICE 'TEST 17 PASS: Inactive value protected';


    -- TEST 18: All saved values remain unchanged.

    SELECT jsonb_agg(to_jsonb(v) ORDER BY v.id)
    INTO v_after_values
    FROM public.custom_field_values v
    WHERE v.project_id = ANY(v_projects);

    IF v_after_values IS DISTINCT FROM v_before_values
    THEN
        RAISE EXCEPTION 'TEST 18 FAIL';
    END IF;

    RAISE NOTICE 'TEST 18 PASS: All values preserved';


    -- TEST 19: Target revisions remain unchanged.

    SELECT jsonb_agg(
        to_jsonb(r)
        ORDER BY
            r.project_id,
            r.field_definition_id,
            r.activity_id
    )
    INTO v_after_revisions
    FROM private.custom_field_value_revisions r
    WHERE r.project_id = ANY(v_projects);

    IF v_after_revisions
        IS DISTINCT FROM v_before_revisions
    THEN
        RAISE EXCEPTION 'TEST 19 FAIL';
    END IF;

    RAISE NOTICE 'TEST 19 PASS: Target revisions preserved';


    -- TEST 20: Aggregate revisions remain unchanged.

    SELECT jsonb_agg(
        to_jsonb(r)
        ORDER BY r.project_id, r.field_definition_id
    )
    INTO v_after_aggregates
    FROM private.custom_field_definition_revisions r
    WHERE r.project_id = ANY(v_projects);

    IF v_after_aggregates
        IS DISTINCT FROM v_before_aggregates
    THEN
        RAISE EXCEPTION 'TEST 20 FAIL';
    END IF;

    RAISE NOTICE 'TEST 20 PASS: Aggregates preserved';


    -- TEST 21: Rejected mutations create no audits.

    IF (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = ANY(v_projects)
    ) <> v_before_audits THEN

        RAISE EXCEPTION 'TEST 21 FAIL';

    END IF;

    RAISE NOTICE 'TEST 21 PASS: Audit state preserved';


    -- TEST 22: Valid nested value removal remains allowed.

    v_result := public.remove_custom_field_value(
        v_project_a,
        v_child_a,
        v_both_a,
        v_child_token,
        'Isolation testing: valid child removal'
    );

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM true

    OR private.get_custom_field_value_revision(
        v_project_a, v_child_a, v_both_a
    ) <> 2

    THEN
        RAISE EXCEPTION 'TEST 22 FAIL';
    END IF;

    RAISE NOTICE 'TEST 22 PASS: Valid removal allowed';


    -- TEST 23: Other targets remain unchanged.

    IF private.get_custom_field_value_snapshot(
        v_project_a, NULL, v_both_a
    ) IS DISTINCT FROM v_token_a

    OR private.get_custom_field_value_snapshot(
        v_project_a, v_stage_a, v_both_a
    ) IS DISTINCT FROM v_stage_token

    OR private.get_custom_field_value_snapshot(
        v_project_b, NULL, v_both_b
    ) IS DISTINCT FROM v_token_b

    THEN
        RAISE EXCEPTION 'TEST 23 FAIL';
    END IF;

    RAISE NOTICE 'TEST 23 PASS: Target independence';


    -- TEST 24: Inactive definition history preserved.

    IF NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE project_id = v_project_a
          AND field_definition_id = v_inactive_a
          AND field_value =
              to_jsonb('Historical field value'::text)
    ) THEN

        RAISE EXCEPTION 'TEST 24 FAIL';

    END IF;

    RAISE NOTICE 'TEST 24 PASS: Inactive history retained';


    RAISE NOTICE '=====================================';
    RAISE NOTICE 'ALL 24 TARGET ISOLATION TESTS PASSED';
    RAISE NOTICE 'CROSS-PROJECT ISOLATION VERIFIED';
    RAISE NOTICE 'FIELD SCOPE PROTECTION VERIFIED';
    RAISE NOTICE 'INACTIVE FIELD PROTECTION VERIFIED';
    RAISE NOTICE 'ROLLING BACK ALL TEST RECORDS';
    RAISE NOTICE '=====================================';

END;
$test$;

ROLLBACK;
