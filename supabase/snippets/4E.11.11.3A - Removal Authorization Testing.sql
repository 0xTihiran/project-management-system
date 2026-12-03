
BEGIN;

DO $test$
DECLARE

    v_pm1 uuid;
    v_pm2 uuid;
    v_tet uuid;
    v_inactive uuid;

    v_project_a uuid;
    v_project_b uuid;
    v_project_c uuid;

    v_definition_a uuid;
    v_definition_b uuid;
    v_definition_c uuid;

    v_today date := private.application_today();

    v_token_a text;
    v_token_b text;
    v_token_c text;

    v_result jsonb;
    v_case record;

    v_before_audits bigint;
    v_after_audits bigint;

    v_before_values jsonb;
    v_after_values jsonb;

    v_before_revisions jsonb;
    v_after_revisions jsonb;

    v_before_aggregate jsonb;
    v_after_aggregate jsonb;

    v_fixture_projects uuid[];

    v_test integer := 0;

BEGIN

    -- ========================================================
    -- TEST 01: Existing test accounts
    -- ========================================================

    SELECT p.id INTO STRICT v_pm1
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.role = 'project_manager'
      AND p.is_active = true;

    SELECT p.id INTO STRICT v_pm2
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm2.test@example.com'
      AND p.role = 'project_manager'
      AND p.is_active = true;

    SELECT p.id INTO STRICT v_tet
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'tet.test@example.com'
      AND p.role = 'technical_evaluation_team'
      AND p.is_active = true;

    SELECT p.id INTO STRICT v_inactive
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'tet.inactive@example.com'
      AND p.role = 'technical_evaluation_team'
      AND p.is_active = false;

    RAISE NOTICE 'TEST 01 PASS: All test accounts verified';


    -- ========================================================
    -- TEST 02: PM1 authentication
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_pm1::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_pm1,
            'role', 'authenticated'
        )::text,
        true
    );

    IF auth.uid() IS DISTINCT FROM v_pm1 THEN
        RAISE EXCEPTION 'TEST 02 FAIL';
    END IF;

    RAISE NOTICE 'TEST 02 PASS: PM1 authenticated';


    -- ========================================================
    -- TEST 03: Shared project fixture
    -- ========================================================

    v_project_a := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code',
                    'CF-AUTH-A-' || gen_random_uuid()::text,
                'name', 'Authorization Project A',
                'planned_start_date', v_today,
                'planned_completion_date', v_today + 90
            ),

            'team_members', jsonb_build_array(
                jsonb_build_object('user_id', v_pm2),
                jsonb_build_object('user_id', v_tet)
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
                'reference', 'Project A original value'
            )
        )
    );

    IF (
        SELECT count(*)
        FROM public.project_members
        WHERE project_id = v_project_a
          AND is_active = true
          AND user_id IN (v_pm2, v_tet)
    ) <> 2 THEN
        RAISE EXCEPTION 'TEST 03 FAIL';
    END IF;

    RAISE NOTICE 'TEST 03 PASS: Shared project created';


    -- ========================================================
    -- TEST 04: Exclusive PM1 project
    -- ========================================================

    v_project_b := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code',
                    'CF-AUTH-B-' || gen_random_uuid()::text,
                'name', 'Authorization Project B',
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
                'reference', 'Project B original value'
            )
        )
    );

    RAISE NOTICE 'TEST 04 PASS: Exclusive PM1 project';


    -- ========================================================
    -- TEST 05: Exclusive PM2 project
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_pm2::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_pm2,
            'role', 'authenticated'
        )::text,
        true
    );

    v_project_c := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code',
                    'CF-AUTH-C-' || gen_random_uuid()::text,
                'name', 'Authorization Project C',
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
                'reference', 'Project C original value'
            )
        )
    );

    RAISE NOTICE 'TEST 05 PASS: Exclusive PM2 project';


    -- ========================================================
    -- TEST 06: Resolve field definitions
    -- ========================================================

    SELECT id INTO STRICT v_definition_a
    FROM public.custom_field_definitions
    WHERE project_id = v_project_a
      AND field_key = 'reference';

    SELECT id INTO STRICT v_definition_b
    FROM public.custom_field_definitions
    WHERE project_id = v_project_b
      AND field_key = 'reference';

    SELECT id INTO STRICT v_definition_c
    FROM public.custom_field_definitions
    WHERE project_id = v_project_c
      AND field_key = 'reference';

    v_fixture_projects := ARRAY[
        v_project_a,
        v_project_b,
        v_project_c
    ];

    RAISE NOTICE 'TEST 06 PASS: Definitions resolved';


    -- ========================================================
    -- TEST 07: Valid initial snapshot tokens
    -- ========================================================

    v_token_a :=
        private.get_custom_field_value_snapshot(
            v_project_a, NULL, v_definition_a
        );

    v_token_b :=
        private.get_custom_field_value_snapshot(
            v_project_b, NULL, v_definition_b
        );

    v_token_c :=
        private.get_custom_field_value_snapshot(
            v_project_c, NULL, v_definition_c
        );

    IF v_token_a IS NULL
       OR v_token_b IS NULL
       OR v_token_c IS NULL
       OR v_token_a !~ '^[0-9a-f]{64}$'
       OR v_token_b !~ '^[0-9a-f]{64}$'
       OR v_token_c !~ '^[0-9a-f]{64}$'
    THEN
        RAISE EXCEPTION 'TEST 07 FAIL';
    END IF;

    RAISE NOTICE 'TEST 07 PASS: Valid snapshots';


    -- ========================================================
    -- TEST 08: Owner PM can remove optional value
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_pm1::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_pm1,
            'role', 'authenticated'
        )::text,
        true
    );

    v_result := public.remove_custom_field_value(
        v_project_a,
        NULL,
        v_definition_a,
        v_token_a,
        'Removal authorization: owner removal'
    );

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM true

    OR private.get_custom_field_value_revision(
        v_project_a, NULL, v_definition_a
    ) <> 2

    THEN
        RAISE EXCEPTION 'TEST 08 FAIL';
    END IF;

    RAISE NOTICE 'TEST 08 PASS: Owner removal';


    -- ========================================================
    -- TEST 09: Owner removal audit identity
    -- ========================================================

    IF (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project_a
          AND reason =
              'Removal authorization: owner removal'
          AND performed_by = v_pm1
          AND performed_by_role = 'project_manager'
          AND before_data IS NOT NULL
          AND after_data IS NULL
    ) <> 1 THEN
        RAISE EXCEPTION 'TEST 09 FAIL';
    END IF;

    RAISE NOTICE 'TEST 09 PASS: Owner audit identity';


    -- ========================================================
    -- TEST 10: Owner recreates value
    -- ========================================================

    v_result := public.upsert_custom_field_value(
        v_project_a,
        NULL,
        v_definition_a,
        to_jsonb('Owner recreated value'::text),
        v_result ->> 'value_snapshot_token',
        'Removal authorization: owner recreation'
    );

    IF (v_result ->> 'created')::boolean
        IS DISTINCT FROM true

    OR private.get_custom_field_value_revision(
        v_project_a, NULL, v_definition_a
    ) <> 3

    THEN
        RAISE EXCEPTION 'TEST 10 FAIL';
    END IF;

    v_token_a := v_result ->> 'value_snapshot_token';

    RAISE NOTICE 'TEST 10 PASS: Owner recreation';


    -- ========================================================
    -- TEST 11: Assigned additional PM can read
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_pm2::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_pm2,
            'role', 'authenticated'
        )::text,
        true
    );

    v_result := public.get_custom_field_values(
        v_project_a, NULL
    );

    IF (v_result ->> 'can_manage_fields')::boolean
        IS DISTINCT FROM true

    OR v_result #>> '{fields,0,snapshot_token}'
        IS DISTINCT FROM v_token_a

    THEN
        RAISE EXCEPTION 'TEST 11 FAIL';
    END IF;

    RAISE NOTICE 'TEST 11 PASS: Assigned PM read access';


    -- ========================================================
    -- TEST 12: Assigned additional PM can remove
    -- ========================================================

    v_result := public.remove_custom_field_value(
        v_project_a,
        NULL,
        v_definition_a,
        v_token_a,
        'Removal authorization: assigned PM removal'
    );

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM true

    OR private.get_custom_field_value_revision(
        v_project_a, NULL, v_definition_a
    ) <> 4

    THEN
        RAISE EXCEPTION 'TEST 12 FAIL';
    END IF;

    RAISE NOTICE 'TEST 12 PASS: Assigned PM removal';


    -- ========================================================
    -- TEST 13: Assigned PM audit identity
    -- ========================================================

    IF (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project_a
          AND reason =
              'Removal authorization: assigned PM removal'
          AND performed_by = v_pm2
          AND performed_by_role = 'project_manager'
          AND before_data IS NOT NULL
          AND after_data IS NULL
    ) <> 1 THEN
        RAISE EXCEPTION 'TEST 13 FAIL';
    END IF;

    RAISE NOTICE 'TEST 13 PASS: Assigned PM audit';


    -- ========================================================
    -- TEST 14: Assigned PM recreates value
    -- ========================================================

    v_result := public.upsert_custom_field_value(
        v_project_a,
        NULL,
        v_definition_a,
        to_jsonb('Assigned PM recreated value'::text),
        v_result ->> 'value_snapshot_token',
        'Removal authorization: assigned PM recreation'
    );

    IF (v_result ->> 'created')::boolean
        IS DISTINCT FROM true

    OR private.get_custom_field_value_revision(
        v_project_a, NULL, v_definition_a
    ) <> 5

    THEN
        RAISE EXCEPTION 'TEST 14 FAIL';
    END IF;

    v_token_a := v_result ->> 'value_snapshot_token';

    RAISE NOTICE 'TEST 14 PASS: Assigned PM recreation';


    -- ========================================================
    -- TEST 15: Assigned TET read access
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

    v_result := public.get_custom_field_values(
        v_project_a, NULL
    );

    IF (v_result ->> 'can_manage_fields')::boolean
        IS DISTINCT FROM false

    OR v_result #>> '{fields,0,field_value}'
        IS DISTINCT FROM 'Assigned PM recreated value'

    OR (v_result #>> '{fields,0,can_edit}')::boolean
        IS DISTINCT FROM false

    OR (v_result #>> '{fields,0,can_clear}')::boolean
        IS DISTINCT FROM false

    OR v_result #>> '{fields,0,snapshot_token}'
        IS NOT NULL

    THEN
        RAISE EXCEPTION 'TEST 15 FAIL';
    END IF;

    RAISE NOTICE 'TEST 15 PASS: TET read-only access';


    -- ========================================================
    -- Capture complete state before unauthorized attempts.
    -- ========================================================

    SELECT count(*) INTO v_before_audits
    FROM public.audit_logs
    WHERE project_id = ANY(v_fixture_projects);

    SELECT jsonb_agg(to_jsonb(v) ORDER BY v.id)
    INTO v_before_values
    FROM public.custom_field_values v
    WHERE v.project_id = ANY(v_fixture_projects);

    SELECT jsonb_agg(
        to_jsonb(r)
        ORDER BY
            r.project_id,
            r.field_definition_id,
            r.activity_id
    )
    INTO v_before_revisions
    FROM private.custom_field_value_revisions r
    WHERE r.project_id = ANY(v_fixture_projects);

    SELECT jsonb_agg(
        to_jsonb(r)
        ORDER BY
            r.project_id,
            r.field_definition_id
    )
    INTO v_before_aggregate
    FROM private.custom_field_definition_revisions r
    WHERE r.project_id = ANY(v_fixture_projects);


    -- ========================================================
    -- TESTS 16–23: Unauthorized removal attempts
    --
    -- Valid snapshot tokens are deliberately supplied.
    -- Authorization must still prevent the mutation.
    -- ========================================================

    v_test := 15;

    FOR v_case IN

        SELECT *
        FROM (
            VALUES

                (
                    'Assigned TET removal',
                    v_tet,
                    v_project_a,
                    v_definition_a,
                    v_token_a
                ),

                (
                    'Unassigned TET removal',
                    v_tet,
                    v_project_b,
                    v_definition_b,
                    v_token_b
                ),

                (
                    'Unassigned PM2 removal',
                    v_pm2,
                    v_project_b,
                    v_definition_b,
                    v_token_b
                ),

                (
                    'Unassigned PM1 removal',
                    v_pm1,
                    v_project_c,
                    v_definition_c,
                    v_token_c
                ),

                (
                    'Inactive TET removal',
                    v_inactive,
                    v_project_a,
                    v_definition_a,
                    v_token_a
                ),

                (
                    'Inactive TET exclusive project',
                    v_inactive,
                    v_project_b,
                    v_definition_b,
                    v_token_b
                ),

                (
                    'Unknown profile removal',
                    gen_random_uuid(),
                    v_project_a,
                    v_definition_a,
                    v_token_a
                ),

                (
                    'Unauthenticated removal',
                    NULL::uuid,
                    v_project_a,
                    v_definition_a,
                    v_token_a
                )

        ) AS cases(
            test_name,
            user_id,
            project_id,
            definition_id,
            snapshot_token
        )

    LOOP

        v_test := v_test + 1;

        PERFORM set_config(
            'request.jwt.claim.sub',
            coalesce(v_case.user_id::text, ''),
            true
        );

        PERFORM set_config(
            'request.jwt.claims',
            CASE
                WHEN v_case.user_id IS NULL
                THEN '{"role":"anon"}'
                ELSE jsonb_build_object(
                    'sub', v_case.user_id,
                    'role', 'authenticated'
                )::text
            END,
            true
        );

        IF auth.uid()
            IS DISTINCT FROM v_case.user_id
        THEN
            RAISE EXCEPTION
                'TEST % FAIL: Authentication context',
                v_test;
        END IF;

        BEGIN

            PERFORM public.remove_custom_field_value(
                v_case.project_id,
                NULL,
                v_case.definition_id,
                v_case.snapshot_token,
                'Removal authorization: denied attempt'
            );

            RAISE EXCEPTION
                'TEST % FAIL: Unauthorized removal: %',
                v_test,
                v_case.test_name;

        EXCEPTION
            WHEN SQLSTATE '42501' THEN NULL;
        END;

        RAISE NOTICE
            'TEST % PASS: % denied',
            v_test,
            v_case.test_name;

    END LOOP;


    -- ========================================================
    -- TESTS 24–28: Unauthorized read attempts
    -- ========================================================

    FOR v_case IN

        SELECT *
        FROM (
            VALUES

                (
                    'Unassigned PM read',
                    v_pm2,
                    v_project_b
                ),

                (
                    'Unassigned TET read',
                    v_tet,
                    v_project_b
                ),

                (
                    'Inactive user read',
                    v_inactive,
                    v_project_a
                ),

                (
                    'Unknown profile read',
                    gen_random_uuid(),
                    v_project_a
                ),

                (
                    'Unauthenticated read',
                    NULL::uuid,
                    v_project_a
                )

        ) AS cases(
            test_name,
            user_id,
            project_id
        )

    LOOP

        v_test := v_test + 1;

        PERFORM set_config(
            'request.jwt.claim.sub',
            coalesce(v_case.user_id::text, ''),
            true
        );

        PERFORM set_config(
            'request.jwt.claims',
            CASE
                WHEN v_case.user_id IS NULL
                THEN '{"role":"anon"}'
                ELSE jsonb_build_object(
                    'sub', v_case.user_id,
                    'role', 'authenticated'
                )::text
            END,
            true
        );

        BEGIN

            PERFORM public.get_custom_field_values(
                v_case.project_id,
                NULL
            );

            RAISE EXCEPTION
                'TEST % FAIL: Unauthorized read: %',
                v_test,
                v_case.test_name;

        EXCEPTION
            WHEN SQLSTATE '42501' THEN NULL;
        END;

        RAISE NOTICE
            'TEST % PASS: % denied',
            v_test,
            v_case.test_name;

    END LOOP;


    -- Restore owner authentication.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_pm1::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_pm1,
            'role', 'authenticated'
        )::text,
        true
    );


    -- ========================================================
    -- TEST 29: Unauthorized attempts preserve all values
    -- ========================================================

    SELECT jsonb_agg(to_jsonb(v) ORDER BY v.id)
    INTO v_after_values
    FROM public.custom_field_values v
    WHERE v.project_id = ANY(v_fixture_projects);

    IF v_after_values
        IS DISTINCT FROM v_before_values
    THEN
        RAISE EXCEPTION 'TEST 29 FAIL';
    END IF;

    RAISE NOTICE 'TEST 29 PASS: All values preserved';


    -- ========================================================
    -- TEST 30: Target revisions unchanged
    -- ========================================================

    SELECT jsonb_agg(
        to_jsonb(r)
        ORDER BY
            r.project_id,
            r.field_definition_id,
            r.activity_id
    )
    INTO v_after_revisions
    FROM private.custom_field_value_revisions r
    WHERE r.project_id = ANY(v_fixture_projects);

    IF v_after_revisions
        IS DISTINCT FROM v_before_revisions
    THEN
        RAISE EXCEPTION 'TEST 30 FAIL';
    END IF;

    RAISE NOTICE 'TEST 30 PASS: Target revisions preserved';


    -- ========================================================
    -- TEST 31: Aggregate revisions unchanged
    -- ========================================================

    SELECT jsonb_agg(
        to_jsonb(r)
        ORDER BY
            r.project_id,
            r.field_definition_id
    )
    INTO v_after_aggregate
    FROM private.custom_field_definition_revisions r
    WHERE r.project_id = ANY(v_fixture_projects);

    IF v_after_aggregate
        IS DISTINCT FROM v_before_aggregate
    THEN
        RAISE EXCEPTION 'TEST 31 FAIL';
    END IF;

    RAISE NOTICE 'TEST 31 PASS: Aggregate revisions preserved';


    -- ========================================================
    -- TEST 32: Unauthorized attempts create no mutation audits
    -- ========================================================

    SELECT count(*) INTO v_after_audits
    FROM public.audit_logs
    WHERE project_id = ANY(v_fixture_projects);

    IF v_after_audits <> v_before_audits

    OR EXISTS (
        SELECT 1
        FROM public.audit_logs
        WHERE project_id = ANY(v_fixture_projects)
          AND reason =
              'Removal authorization: denied attempt'
    )

    THEN
        RAISE EXCEPTION 'TEST 32 FAIL';
    END IF;

    RAISE NOTICE 'TEST 32 PASS: Audit integrity preserved';


    -- ========================================================
    -- TEST 33: Snapshot tokens remain valid and unchanged
    -- ========================================================

    IF private.get_custom_field_value_snapshot(
        v_project_a, NULL, v_definition_a
    ) IS DISTINCT FROM v_token_a

    OR private.get_custom_field_value_snapshot(
        v_project_b, NULL, v_definition_b
    ) IS DISTINCT FROM v_token_b

    OR private.get_custom_field_value_snapshot(
        v_project_c, NULL, v_definition_c
    ) IS DISTINCT FROM v_token_c

    THEN
        RAISE EXCEPTION 'TEST 33 FAIL';
    END IF;

    RAISE NOTICE 'TEST 33 PASS: Snapshot integrity';


    -- ========================================================
    -- TEST 34: Owner retains authorized access
    -- ========================================================

    v_result := public.remove_custom_field_value(
        v_project_b,
        NULL,
        v_definition_b,
        v_token_b,
        'Removal authorization: final owner removal'
    );

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM true

    OR private.get_custom_field_value_revision(
        v_project_b, NULL, v_definition_b
    ) <> 2

    THEN
        RAISE EXCEPTION 'TEST 34 FAIL';
    END IF;

    RAISE NOTICE 'TEST 34 PASS: Owner access retained';


    -- ========================================================
    -- TEST 35: Final project isolation
    -- ========================================================

    IF private.get_custom_field_value_revision(
        v_project_a, NULL, v_definition_a
    ) <> 5

    OR private.get_custom_field_value_revision(
        v_project_b, NULL, v_definition_b
    ) <> 2

    OR private.get_custom_field_value_revision(
        v_project_c, NULL, v_definition_c
    ) <> 1

    OR (
        SELECT count(*)
        FROM public.custom_field_values
        WHERE project_id = ANY(v_fixture_projects)
    ) <> 2

    THEN
        RAISE EXCEPTION 'TEST 35 FAIL';
    END IF;

    RAISE NOTICE 'TEST 35 PASS: Project isolation';


    RAISE NOTICE '=======================================';
    RAISE NOTICE 'ALL 35 AUTHORIZATION TESTS PASSED';
    RAISE NOTICE 'OWNER AND ASSIGNED PM ACCESS VERIFIED';
    RAISE NOTICE 'TET READ-ONLY ACCESS VERIFIED';
    RAISE NOTICE 'UNAUTHORIZED MUTATIONS REJECTED';
    RAISE NOTICE 'VALUES AND REVISIONS PRESERVED';
    RAISE NOTICE 'ROLLING BACK ALL TEST RECORDS';
    RAISE NOTICE '=======================================';

END;
$test$;

ROLLBACK;
