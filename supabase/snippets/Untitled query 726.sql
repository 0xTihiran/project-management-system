
BEGIN;

DO $test$
DECLARE
    v_pm uuid;
    v_project uuid;
    v_definition uuid;

    v_today date := private.application_today();

    v_initial_token text;
    v_created_token text;
    v_removed_token text;

    v_initial_definition_token text;
    v_result jsonb;

BEGIN

    SELECT p.id INTO STRICT v_pm
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.is_active = true
      AND p.role = 'project_manager';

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

    v_project := public.create_project(
        jsonb_build_object(
            'project', jsonb_build_object(
                'project_code',
                    'CF-REV-VERIFY-' ||
                    gen_random_uuid()::text,
                'name', 'Revision Verification',
                'planned_start_date', v_today,
                'planned_completion_date', v_today + 90
            ),
            'custom_field_definitions',
                jsonb_build_array(
                    jsonb_build_object(
                        'field_key', 'revision_test',
                        'field_label', 'Revision Test',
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
      AND field_key = 'revision_test';


    -- TEST 11: Initial revision.

    IF private.get_custom_field_value_revision(
        v_project, NULL, v_definition
    ) <> 0 THEN
        RAISE EXCEPTION 'TEST 11 FAIL';
    END IF;

    RAISE NOTICE 'TEST 11 PASS: Initial revision 0';


    v_initial_token :=
        private.get_custom_field_value_snapshot(
            v_project, NULL, v_definition
        );

    v_initial_definition_token :=
        private.get_custom_field_definition_snapshot(
            v_project, v_definition
        );


    -- TEST 12: Creation revision.

    v_result := public.upsert_custom_field_value(
        v_project,
        NULL,
        v_definition,
        to_jsonb('Revision test value'::text),
        v_initial_token,
        'Revision verification: creation'
    );

    v_created_token :=
        v_result ->> 'value_snapshot_token';

    IF private.get_custom_field_value_revision(
        v_project, NULL, v_definition
    ) <> 1
    OR private.get_custom_field_definition_revision(
        v_project, v_definition
    ) <> 1
    THEN
        RAISE EXCEPTION 'TEST 12 FAIL';
    END IF;

    RAISE NOTICE 'TEST 12 PASS: Creation revision 1';


    -- TEST 13: Removal revision.

    v_result := public.remove_custom_field_value(
        v_project,
        NULL,
        v_definition,
        v_created_token,
        'Revision verification: removal'
    );

    v_removed_token :=
        v_result ->> 'value_snapshot_token';

    IF private.get_custom_field_value_revision(
        v_project, NULL, v_definition
    ) <> 2
    OR private.get_custom_field_definition_revision(
        v_project, v_definition
    ) <> 2
    OR (v_result ->> 'removed')::boolean
        IS DISTINCT FROM true
    THEN
        RAISE EXCEPTION 'TEST 13 FAIL';
    END IF;

    RAISE NOTICE 'TEST 13 PASS: Removal revision 2';


    -- TEST 14: ABA protection.

    IF v_removed_token IS NULL
       OR v_initial_token IS NULL
       OR v_created_token IS NULL
       OR v_removed_token = v_initial_token
       OR v_removed_token = v_created_token
    THEN
        RAISE EXCEPTION
            'TEST 14 FAIL: Snapshot token reused';
    END IF;

    RAISE NOTICE
        'TEST 14 PASS: ABA protection verified';


    -- TEST 15: Definition snapshot protection.

    IF private.get_custom_field_definition_snapshot(
        v_project, v_definition
    ) IS NOT DISTINCT FROM v_initial_definition_token
    THEN
        RAISE EXCEPTION 'TEST 15 FAIL';
    END IF;

    RAISE NOTICE
        'TEST 15 PASS: Definition snapshot changed';


    -- TEST 16: Stale empty-state token rejected.

    BEGIN

        PERFORM public.upsert_custom_field_value(
            v_project,
            NULL,
            v_definition,
            to_jsonb('Stale value'::text),
            v_initial_token,
            'Revision verification: stale attempt'
        );

        RAISE EXCEPTION
            'TEST 16 FAIL: Stale token accepted';

    EXCEPTION
        WHEN SQLSTATE '40001' THEN NULL;
    END;

    RAISE NOTICE
        'TEST 16 PASS: Stale token rejected';


    -- TEST 17: No-op removal preserves revisions.

    v_result := public.remove_custom_field_value(
        v_project,
        NULL,
        v_definition,
        v_removed_token,
        'Revision verification: no-op'
    );

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM false

    OR private.get_custom_field_value_revision(
        v_project, NULL, v_definition
    ) <> 2

    OR private.get_custom_field_definition_revision(
        v_project, v_definition
    ) <> 2

    OR v_result ->> 'value_snapshot_token'
        IS DISTINCT FROM v_removed_token

    THEN
        RAISE EXCEPTION 'TEST 17 FAIL';
    END IF;

    RAISE NOTICE
        'TEST 17 PASS: No-op revision unchanged';


    -- TEST 18: Recreation with fresh token.

    v_result := public.upsert_custom_field_value(
        v_project,
        NULL,
        v_definition,
        to_jsonb('Recreated value'::text),
        v_removed_token,
        'Revision verification: recreation'
    );

    IF (v_result ->> 'created')::boolean
        IS DISTINCT FROM true

    OR private.get_custom_field_value_revision(
        v_project, NULL, v_definition
    ) <> 3

    OR private.get_custom_field_definition_revision(
        v_project, v_definition
    ) <> 3

    THEN
        RAISE EXCEPTION 'TEST 18 FAIL';
    END IF;

    RAISE NOTICE
        'TEST 18 PASS: Recreation revision 3';


    RAISE NOTICE '====================================';
    RAISE NOTICE 'ALL 8 REVISION SMOKE TESTS PASSED';
    RAISE NOTICE 'ABA LIMITATION RESOLVED';
    RAISE NOTICE 'ROLLING BACK TEST DATA';
    RAISE NOTICE '====================================';

END;
$test$;

ROLLBACK;
