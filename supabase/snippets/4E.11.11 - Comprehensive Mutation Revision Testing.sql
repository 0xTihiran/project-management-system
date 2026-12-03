
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_project uuid;
    v_stage uuid;
    v_child uuid;

    v_reference uuid;
    v_independent uuid;
    v_required uuid;
    v_planned uuid;

    v_today date := private.application_today();

    v_result jsonb;

    v_token text;
    v_old_token text;
    v_empty_token text;

    v_project_token text;
    v_stage_token text;
    v_child_token text;

    v_definition_token text;
    v_independent_token text;

    v_before_revision bigint;
    v_before_definition_revision bigint;

    v_before_audits bigint;

    v_before_values jsonb;
    v_after_values jsonb;

    v_before_revisions jsonb;
    v_after_revisions jsonb;

    v_iteration integer;

BEGIN

    -- ========================================================
    -- TEST 01: Active PM authentication
    -- ========================================================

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

    RAISE NOTICE 'TEST 01 PASS: PM authentication';


    -- ========================================================
    -- TEST 02: Create comprehensive fixture
    -- ========================================================

    v_project := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code',
                    'CF-REV-COMP-' ||
                    gen_random_uuid()::text,
                'name',
                    'Comprehensive Revision Test',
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
                        'field_key', 'independent',
                        'field_label', 'Independent Field',
                        'field_type', 'number',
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
                        'field_key', 'locked_date',
                        'field_label', 'Locked Date',
                        'field_type', 'planned_date',
                        'field_scope', 'project',
                        'is_required', false
                    )

                ),

            'custom_fields', jsonb_build_object(
                'reference', 'Project reference',
                'independent', 0,
                'required_reference', 'Required project',
                'locked_date', v_today + 30
            ),

            'activities', jsonb_build_array(

                jsonb_build_object(
                    'name', 'Stage A',
                    'planned_completion_date', v_today + 60,

                    'custom_fields', jsonb_build_object(
                        'reference', 'Stage reference',
                        'required_reference', 'Required stage'
                    ),

                    'children', jsonb_build_array(

                        jsonb_build_object(
                            'name', 'Sub-part A.1',
                            'planned_completion_date',
                                v_today + 30,

                            'custom_fields',
                                jsonb_build_object(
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
      AND parent_id = v_stage
      AND name = 'Sub-part A.1';

    SELECT id INTO STRICT v_reference
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'reference';

    SELECT id INTO STRICT v_independent
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'independent';

    SELECT id INTO STRICT v_required
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'required_reference';

    SELECT id INTO STRICT v_planned
    FROM public.custom_field_definitions
    WHERE project_id = v_project
      AND field_key = 'locked_date';

    RAISE NOTICE 'TEST 02 PASS: Fixture created';


    -- ========================================================
    -- TEST 03: Initial target revisions
    -- ========================================================

    IF private.get_custom_field_value_revision(
        v_project, NULL, v_reference
    ) <> 1

    OR private.get_custom_field_value_revision(
        v_project, v_stage, v_reference
    ) <> 1

    OR private.get_custom_field_value_revision(
        v_project, v_child, v_reference
    ) <> 0

    OR private.get_custom_field_value_revision(
        v_project, NULL, v_independent
    ) <> 1

    OR private.get_custom_field_value_revision(
        v_project, NULL, v_planned
    ) <> 1

    THEN
        RAISE EXCEPTION 'TEST 03 FAIL';
    END IF;

    RAISE NOTICE 'TEST 03 PASS: Initial target revisions';


    -- ========================================================
    -- TEST 04: Initial aggregate revisions
    -- ========================================================

    IF private.get_custom_field_definition_revision(
        v_project, v_reference
    ) <> 2

    OR private.get_custom_field_definition_revision(
        v_project, v_independent
    ) <> 1

    OR private.get_custom_field_definition_revision(
        v_project, v_required
    ) <> 3

    OR private.get_custom_field_definition_revision(
        v_project, v_planned
    ) <> 1

    THEN
        RAISE EXCEPTION 'TEST 04 FAIL';
    END IF;

    RAISE NOTICE 'TEST 04 PASS: Aggregate revisions';


    -- Capture independent snapshots.

    v_project_token :=
        private.get_custom_field_value_snapshot(
            v_project, NULL, v_reference
        );

    v_stage_token :=
        private.get_custom_field_value_snapshot(
            v_project, v_stage, v_reference
        );

    v_child_token :=
        private.get_custom_field_value_snapshot(
            v_project, v_child, v_reference
        );

    v_independent_token :=
        private.get_custom_field_definition_snapshot(
            v_project, v_independent
        );

    v_definition_token :=
        private.get_custom_field_definition_snapshot(
            v_project, v_reference
        );


    -- ========================================================
    -- TEST 05: Actual value update increments revision
    -- ========================================================

    v_result := public.upsert_custom_field_value(
        v_project,
        NULL,
        v_reference,
        to_jsonb('Updated project reference'::text),
        v_project_token,
        'Revision comprehensive: actual update'
    );

    v_token := v_result ->> 'value_snapshot_token';

    IF (v_result ->> 'changed')::boolean
        IS DISTINCT FROM true

    OR (v_result ->> 'created')::boolean
        IS DISTINCT FROM false

    OR private.get_custom_field_value_revision(
        v_project, NULL, v_reference
    ) <> 2

    OR private.get_custom_field_definition_revision(
        v_project, v_reference
    ) <> 3

    OR v_token IS NULL
    OR v_token = v_project_token

    THEN
        RAISE EXCEPTION 'TEST 05 FAIL';
    END IF;

    RAISE NOTICE 'TEST 05 PASS: Actual update';


    -- ========================================================
    -- TEST 06: Nested target independence
    -- ========================================================

    IF private.get_custom_field_value_revision(
        v_project, v_stage, v_reference
    ) <> 1

    OR private.get_custom_field_value_revision(
        v_project, v_child, v_reference
    ) <> 0

    OR private.get_custom_field_value_snapshot(
        v_project, v_stage, v_reference
    ) IS DISTINCT FROM v_stage_token

    OR private.get_custom_field_value_snapshot(
        v_project, v_child, v_reference
    ) IS DISTINCT FROM v_child_token

    THEN
        RAISE EXCEPTION 'TEST 06 FAIL';
    END IF;

    RAISE NOTICE 'TEST 06 PASS: Nested independence';


    -- ========================================================
    -- TEST 07: Independent definition unchanged
    -- ========================================================

    IF private.get_custom_field_definition_revision(
        v_project, v_independent
    ) <> 1

    OR private.get_custom_field_definition_snapshot(
        v_project, v_independent
    ) IS DISTINCT FROM v_independent_token

    THEN
        RAISE EXCEPTION 'TEST 07 FAIL';
    END IF;

    RAISE NOTICE 'TEST 07 PASS: Definition independence';


    -- ========================================================
    -- TEST 08: Aggregate definition snapshot changed
    -- ========================================================

    IF private.get_custom_field_definition_snapshot(
        v_project, v_reference
    ) IS NOT DISTINCT FROM v_definition_token

    THEN
        RAISE EXCEPTION 'TEST 08 FAIL';
    END IF;

    RAISE NOTICE 'TEST 08 PASS: Aggregate snapshot changed';


    -- ========================================================
    -- TEST 09: Identical update is a no-op
    -- ========================================================

    SELECT count(*) INTO v_before_audits
    FROM public.audit_logs
    WHERE project_id = v_project;

    v_result := public.upsert_custom_field_value(
        v_project,
        NULL,
        v_reference,
        to_jsonb('Updated project reference'::text),
        v_token,
        'Revision comprehensive: identical update'
    );

    IF (v_result ->> 'changed')::boolean
        IS DISTINCT FROM false

    OR v_result ->> 'value_snapshot_token'
        IS DISTINCT FROM v_token

    OR private.get_custom_field_value_revision(
        v_project, NULL, v_reference
    ) <> 2

    OR private.get_custom_field_definition_revision(
        v_project, v_reference
    ) <> 3

    OR (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
    ) <> v_before_audits

    THEN
        RAISE EXCEPTION 'TEST 09 FAIL';
    END IF;

    RAISE NOTICE 'TEST 09 PASS: Identical update';


    -- ========================================================
    -- TEST 10: Remove nested stage value
    -- ========================================================

    v_result := public.remove_custom_field_value(
        v_project,
        v_stage,
        v_reference,
        v_stage_token,
        'Revision comprehensive: stage removal'
    );

    v_empty_token :=
        v_result ->> 'value_snapshot_token';

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM true

    OR private.get_custom_field_value_revision(
        v_project, v_stage, v_reference
    ) <> 2

    OR private.get_custom_field_definition_revision(
        v_project, v_reference
    ) <> 4

    OR EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND activity_id = v_stage
          AND field_definition_id = v_reference
    )

    THEN
        RAISE EXCEPTION 'TEST 10 FAIL';
    END IF;

    RAISE NOTICE 'TEST 10 PASS: Stage removal';


    -- ========================================================
    -- TEST 11: Revision persists without value row
    -- ========================================================

    IF NOT EXISTS (
        SELECT 1
        FROM private.custom_field_value_revisions
        WHERE project_id = v_project
          AND activity_id = v_stage
          AND field_definition_id = v_reference
          AND revision = 2
    ) THEN
        RAISE EXCEPTION 'TEST 11 FAIL';
    END IF;

    RAISE NOTICE 'TEST 11 PASS: Persistent empty revision';


    -- ========================================================
    -- TEST 12: Parent and child tokens remain independent
    -- ========================================================

    IF private.get_custom_field_value_snapshot(
        v_project, NULL, v_reference
    ) IS DISTINCT FROM v_token

    OR private.get_custom_field_value_snapshot(
        v_project, v_child, v_reference
    ) IS DISTINCT FROM v_child_token

    THEN
        RAISE EXCEPTION 'TEST 12 FAIL';
    END IF;

    RAISE NOTICE 'TEST 12 PASS: Unrelated tokens unchanged';


    -- ========================================================
    -- TEST 13: Repeated empty removal is a no-op
    -- ========================================================

    SELECT count(*) INTO v_before_audits
    FROM public.audit_logs
    WHERE project_id = v_project;

    v_result := public.remove_custom_field_value(
        v_project,
        v_stage,
        v_reference,
        v_empty_token,
        'Revision comprehensive: empty no-op'
    );

    IF (v_result ->> 'removed')::boolean
        IS DISTINCT FROM false

    OR private.get_custom_field_value_revision(
        v_project, v_stage, v_reference
    ) <> 2

    OR private.get_custom_field_definition_revision(
        v_project, v_reference
    ) <> 4

    OR v_result ->> 'value_snapshot_token'
        IS DISTINCT FROM v_empty_token

    OR (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
    ) <> v_before_audits

    THEN
        RAISE EXCEPTION 'TEST 13 FAIL';
    END IF;

    RAISE NOTICE 'TEST 13 PASS: Empty no-op';


    -- ========================================================
    -- TEST 14: Recreate removed stage value
    -- ========================================================

    v_result := public.upsert_custom_field_value(
        v_project,
        v_stage,
        v_reference,
        to_jsonb('Recreated stage reference'::text),
        v_empty_token,
        'Revision comprehensive: stage recreation'
    );

    IF (v_result ->> 'created')::boolean
        IS DISTINCT FROM true

    OR private.get_custom_field_value_revision(
        v_project, v_stage, v_reference
    ) <> 3

    OR private.get_custom_field_definition_revision(
        v_project, v_reference
    ) <> 5

    THEN
        RAISE EXCEPTION 'TEST 14 FAIL';
    END IF;

    RAISE NOTICE 'TEST 14 PASS: Stage recreation';


    -- ========================================================
    -- TEST 15: First child value creation
    -- ========================================================

    v_result := public.upsert_custom_field_value(
        v_project,
        v_child,
        v_reference,
        to_jsonb('First child reference'::text),
        v_child_token,
        'Revision comprehensive: child creation'
    );

    IF private.get_custom_field_value_revision(
        v_project, v_child, v_reference
    ) <> 1

    OR private.get_custom_field_definition_revision(
        v_project, v_reference
    ) <> 6

    THEN
        RAISE EXCEPTION 'TEST 15 FAIL';
    END IF;

    RAISE NOTICE 'TEST 15 PASS: First child value';


    -- ========================================================
    -- TEST 16: Multiple ABA cycles
    -- ========================================================

    FOR v_iteration IN 1..5 LOOP

        v_old_token :=
            private.get_custom_field_value_snapshot(
                v_project, v_child, v_reference
            );

        v_before_revision :=
            private.get_custom_field_value_revision(
                v_project, v_child, v_reference
            );

        v_result := public.remove_custom_field_value(
            v_project,
            v_child,
            v_reference,
            v_old_token,
            'Revision comprehensive: cycle removal'
        );

        v_empty_token :=
            v_result ->> 'value_snapshot_token';

        v_result := public.upsert_custom_field_value(
            v_project,
            v_child,
            v_reference,
            to_jsonb('First child reference'::text),
            v_empty_token,
            'Revision comprehensive: cycle recreation'
        );

        IF private.get_custom_field_value_revision(
            v_project, v_child, v_reference
        ) <> v_before_revision + 2

        OR v_result ->> 'value_snapshot_token'
            IS NOT DISTINCT FROM v_old_token

        THEN
            RAISE EXCEPTION
                'TEST 16 FAIL: Cycle %',
                v_iteration;
        END IF;

    END LOOP;

    IF private.get_custom_field_value_revision(
        v_project, v_child, v_reference
    ) <> 11

    OR private.get_custom_field_definition_revision(
        v_project, v_reference
    ) <> 16

    THEN
        RAISE EXCEPTION 'TEST 16 FAIL: Final revisions';
    END IF;

    RAISE NOTICE 'TEST 16 PASS: Five mutation cycles';


    -- ========================================================
    -- TEST 17: Original empty token remains stale
    -- ========================================================

    BEGIN

        PERFORM public.upsert_custom_field_value(
            v_project,
            v_child,
            v_reference,
            to_jsonb('Stale child value'::text),
            v_child_token,
            'Revision comprehensive: stale child'
        );

        RAISE EXCEPTION 'TEST 17 FAIL';

    EXCEPTION
        WHEN SQLSTATE '40001' THEN NULL;
    END;

    RAISE NOTICE 'TEST 17 PASS: Original token stale';


    -- ========================================================
    -- TEST 18: Failed mutation leaves revisions unchanged
    -- ========================================================

    IF private.get_custom_field_value_revision(
        v_project, v_child, v_reference
    ) <> 11

    OR private.get_custom_field_definition_revision(
        v_project, v_reference
    ) <> 16

    OR EXISTS (
        SELECT 1
        FROM public.audit_logs
        WHERE project_id = v_project
          AND reason =
              'Revision comprehensive: stale child'
    )

    THEN
        RAISE EXCEPTION 'TEST 18 FAIL';
    END IF;

    RAISE NOTICE 'TEST 18 PASS: Failed mutation atomicity';


    -- ========================================================
    -- TEST 19: Required value removal rejected
    -- ========================================================

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            v_child,
            v_required,
            private.get_custom_field_value_snapshot(
                v_project, v_child, v_required
            ),
            'Revision comprehensive: required removal'
        );

        RAISE EXCEPTION 'TEST 19 FAIL';

    EXCEPTION
        WHEN SQLSTATE '23514' THEN NULL;
    END;

    IF private.get_custom_field_value_revision(
        v_project, v_child, v_required
    ) <> 1

    OR private.get_custom_field_definition_revision(
        v_project, v_required
    ) <> 3

    THEN
        RAISE EXCEPTION 'TEST 19 FAIL: Revision changed';
    END IF;

    RAISE NOTICE 'TEST 19 PASS: Required protection';


    -- ========================================================
    -- TEST 20: Locked planned date removal rejected
    -- ========================================================

    BEGIN

        PERFORM public.remove_custom_field_value(
            v_project,
            NULL,
            v_planned,
            private.get_custom_field_value_snapshot(
                v_project, NULL, v_planned
            ),
            'Revision comprehensive: locked removal'
        );

        RAISE EXCEPTION 'TEST 20 FAIL';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;
    END;

    IF private.get_custom_field_value_revision(
        v_project, NULL, v_planned
    ) <> 1

    OR private.get_custom_field_definition_revision(
        v_project, v_planned
    ) <> 1

    THEN
        RAISE EXCEPTION 'TEST 20 FAIL: Revision changed';
    END IF;

    RAISE NOTICE 'TEST 20 PASS: Locked removal protection';


    -- ========================================================
    -- TEST 21: Locked planned date update rejected
    -- ========================================================

    BEGIN

        PERFORM public.upsert_custom_field_value(
            v_project,
            NULL,
            v_planned,
            to_jsonb(v_today + 31),
            private.get_custom_field_value_snapshot(
                v_project, NULL, v_planned
            ),
            'Revision comprehensive: locked update'
        );

        RAISE EXCEPTION 'TEST 21 FAIL';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;
    END;

    IF private.get_custom_field_value_revision(
        v_project, NULL, v_planned
    ) <> 1

    OR NOT EXISTS (
        SELECT 1
        FROM public.custom_field_values
        WHERE field_definition_id = v_planned
          AND field_value = to_jsonb(v_today + 30)
          AND is_locked = true
    )

    THEN
        RAISE EXCEPTION 'TEST 21 FAIL: Locked integrity';
    END IF;

    RAISE NOTICE 'TEST 21 PASS: Locked update protection';


    -- ========================================================
    -- TEST 22: Invalid typed value rejected
    -- ========================================================

    BEGIN

        PERFORM public.upsert_custom_field_value(
            v_project,
            NULL,
            v_independent,
            to_jsonb('Not a number'::text),
            private.get_custom_field_value_snapshot(
                v_project, NULL, v_independent
            ),
            'Revision comprehensive: invalid number'
        );

        RAISE EXCEPTION 'TEST 22 FAIL';

    EXCEPTION
        WHEN SQLSTATE '22023' THEN NULL;
    END;

    IF private.get_custom_field_value_revision(
        v_project, NULL, v_independent
    ) <> 1

    OR private.get_custom_field_definition_revision(
        v_project, v_independent
    ) <> 1

    THEN
        RAISE EXCEPTION 'TEST 22 FAIL: Revision changed';
    END IF;

    RAISE NOTICE 'TEST 22 PASS: Typed value protection';


    -- ========================================================
    -- TEST 23: Target revision deletion prohibited
    -- ========================================================

    BEGIN

        DELETE FROM private.custom_field_value_revisions
        WHERE project_id = v_project
          AND field_definition_id = v_reference;

        RAISE EXCEPTION 'TEST 23 FAIL';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;
    END;

    RAISE NOTICE 'TEST 23 PASS: Target deletion blocked';


    -- ========================================================
    -- TEST 24: Definition revision deletion prohibited
    -- ========================================================

    BEGIN

        DELETE FROM
            private.custom_field_definition_revisions
        WHERE project_id = v_project
          AND field_definition_id = v_reference;

        RAISE EXCEPTION 'TEST 24 FAIL';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;
    END;

    RAISE NOTICE 'TEST 24 PASS: Aggregate deletion blocked';


    -- ========================================================
    -- TEST 25: Revision decrease prohibited
    -- ========================================================

    BEGIN

        UPDATE private.custom_field_value_revisions
        SET revision = revision - 1
        WHERE project_id = v_project
          AND activity_id IS NULL
          AND field_definition_id = v_reference;

        RAISE EXCEPTION 'TEST 25 FAIL';

    EXCEPTION
        WHEN SQLSTATE '23514' THEN NULL;
    END;

    RAISE NOTICE 'TEST 25 PASS: Revision decrease blocked';


    -- ========================================================
    -- TEST 26: Arbitrary revision jump prohibited
    -- ========================================================

    BEGIN

        UPDATE private.custom_field_definition_revisions
        SET revision = revision + 10
        WHERE project_id = v_project
          AND field_definition_id = v_reference;

        RAISE EXCEPTION 'TEST 26 FAIL';

    EXCEPTION
        WHEN SQLSTATE '23514' THEN NULL;
    END;

    RAISE NOTICE 'TEST 26 PASS: Revision jump blocked';


    -- ========================================================
    -- TEST 27: Target identity modification prohibited
    -- ========================================================

    BEGIN

        UPDATE private.custom_field_value_revisions
        SET
            activity_id = v_stage,
            revision = revision + 1
        WHERE project_id = v_project
          AND activity_id IS NULL
          AND field_definition_id = v_independent;

        RAISE EXCEPTION 'TEST 27 FAIL';

    EXCEPTION
        WHEN SQLSTATE '23514' THEN NULL;
    END;

    RAISE NOTICE 'TEST 27 PASS: Target identity protected';


    -- ========================================================
    -- TEST 28: Definition identity modification prohibited
    -- ========================================================

    BEGIN

        UPDATE private.custom_field_definition_revisions
        SET
            field_definition_id = v_independent,
            revision = revision + 1
        WHERE project_id = v_project
          AND field_definition_id = v_reference;

        RAISE EXCEPTION 'TEST 28 FAIL';

    EXCEPTION
        WHEN SQLSTATE '23514' THEN NULL;
    END;

    RAISE NOTICE 'TEST 28 PASS: Definition identity protected';


    -- ========================================================
    -- TEST 29: Target revision truncate prohibited
    -- ========================================================

    BEGIN

        TRUNCATE TABLE
            private.custom_field_value_revisions;

        RAISE EXCEPTION 'TEST 29 FAIL';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;
    END;

    RAISE NOTICE 'TEST 29 PASS: Target truncate blocked';


    -- ========================================================
    -- TEST 30: Aggregate revision truncate prohibited
    -- ========================================================

    BEGIN

        TRUNCATE TABLE
            private.custom_field_definition_revisions;

        RAISE EXCEPTION 'TEST 30 FAIL';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN NULL;
    END;

    RAISE NOTICE 'TEST 30 PASS: Aggregate truncate blocked';


    -- ========================================================
    -- TEST 31: Subtransaction rollback
    -- ========================================================

    SELECT coalesce(
        jsonb_agg(to_jsonb(v) ORDER BY v.id),
        '[]'::jsonb
    )
    INTO v_before_values
    FROM public.custom_field_values v
    WHERE v.project_id = v_project;

    SELECT coalesce(
        jsonb_agg(
            to_jsonb(r)
            ORDER BY r.field_definition_id, r.activity_id
        ),
        '[]'::jsonb
    )
    INTO v_before_revisions
    FROM private.custom_field_value_revisions r
    WHERE r.project_id = v_project;

    v_before_definition_revision :=
        private.get_custom_field_definition_revision(
            v_project, v_reference
        );

    SELECT count(*) INTO v_before_audits
    FROM public.audit_logs
    WHERE project_id = v_project;

    BEGIN

        v_result := public.remove_custom_field_value(
            v_project,
            v_child,
            v_reference,
            private.get_custom_field_value_snapshot(
                v_project, v_child, v_reference
            ),
            'Revision comprehensive: rollback removal'
        );

        IF (v_result ->> 'removed')::boolean
            IS DISTINCT FROM true
        THEN
            RAISE EXCEPTION
                'TEST 31 FAIL: Removal not executed';
        END IF;

        IF private.get_custom_field_value_revision(
            v_project, v_child, v_reference
        ) <> 12 THEN
            RAISE EXCEPTION
                'TEST 31 FAIL: Temporary revision';
        END IF;

        -- Deliberately roll back this subtransaction.

        RAISE EXCEPTION
            USING
                ERRCODE = 'P9001',
                MESSAGE = 'Intentional test rollback';

    EXCEPTION
        WHEN SQLSTATE 'P9001' THEN NULL;
    END;

    SELECT coalesce(
        jsonb_agg(to_jsonb(v) ORDER BY v.id),
        '[]'::jsonb
    )
    INTO v_after_values
    FROM public.custom_field_values v
    WHERE v.project_id = v_project;

    SELECT coalesce(
        jsonb_agg(
            to_jsonb(r)
            ORDER BY r.field_definition_id, r.activity_id
        ),
        '[]'::jsonb
    )
    INTO v_after_revisions
    FROM private.custom_field_value_revisions r
    WHERE r.project_id = v_project;

    IF v_after_values
        IS DISTINCT FROM v_before_values

    OR v_after_revisions
        IS DISTINCT FROM v_before_revisions

    OR private.get_custom_field_definition_revision(
        v_project, v_reference
    ) <> v_before_definition_revision

    OR (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
    ) <> v_before_audits

    THEN
        RAISE EXCEPTION 'TEST 31 FAIL: Rollback integrity';
    END IF;

    RAISE NOTICE 'TEST 31 PASS: Subtransaction rollback';


    -- ========================================================
    -- TEST 32: Final aggregate revision consistency
    -- ========================================================

    IF EXISTS (

        SELECT 1

        FROM private.custom_field_definition_revisions d

        WHERE d.project_id = v_project

          AND d.revision IS DISTINCT FROM (

              SELECT coalesce(sum(r.revision), 0)

              FROM private.custom_field_value_revisions r

              WHERE r.project_id = d.project_id

                AND r.field_definition_id =
                    d.field_definition_id

          )

    ) THEN
        RAISE EXCEPTION 'TEST 32 FAIL';
    END IF;

    RAISE NOTICE 'TEST 32 PASS: Aggregate consistency';


    -- ========================================================
    -- TEST 33: Required fields and baselines preserved
    -- ========================================================

    PERFORM private.validate_required_custom_fields(
        v_project, NULL
    );

    IF (
        SELECT count(*)
        FROM public.planned_baselines
        WHERE project_id = v_project
    ) <> 4

    OR (
        SELECT count(*)
        FROM public.custom_field_values
        WHERE project_id = v_project
          AND field_definition_id = v_required
    ) <> 3

    THEN
        RAISE EXCEPTION 'TEST 33 FAIL';
    END IF;

    RAISE NOTICE 'TEST 33 PASS: Required and baseline integrity';


    -- ========================================================
    -- TEST 34: Audit History integrity
    -- ========================================================

    IF (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
          AND entity_type = 'custom_field'
          AND reason LIKE 'Revision comprehensive:%'
    ) <> 14

    OR (
        SELECT count(*)
        FROM public.audit_logs
        WHERE project_id = v_project
          AND entity_type = 'custom_field'
          AND reason LIKE 'Revision comprehensive:%'
          AND before_data IS NOT NULL
          AND after_data IS NULL
    ) <> 6

    OR EXISTS (
        SELECT 1
        FROM public.audit_logs
        WHERE project_id = v_project
          AND reason LIKE 'Revision comprehensive:%'
          AND performed_by IS DISTINCT FROM v_pm
    )

    THEN
        RAISE EXCEPTION 'TEST 34 FAIL: Audit integrity';
    END IF;

    RAISE NOTICE 'TEST 34 PASS: Audit History';


    -- ========================================================
    -- TEST 35: Final revision state
    -- ========================================================

    IF private.get_custom_field_value_revision(
        v_project, NULL, v_reference
    ) <> 2

    OR private.get_custom_field_value_revision(
        v_project, v_stage, v_reference
    ) <> 3

    OR private.get_custom_field_value_revision(
        v_project, v_child, v_reference
    ) <> 11

    OR private.get_custom_field_definition_revision(
        v_project, v_reference
    ) <> 16

    OR (
        SELECT count(*)
        FROM private.custom_field_value_revisions
        WHERE project_id = v_project
    ) <> 8

    OR (
        SELECT count(*)
        FROM private.custom_field_definition_revisions
        WHERE project_id = v_project
    ) <> 4

    THEN
        RAISE EXCEPTION 'TEST 35 FAIL';
    END IF;

    RAISE NOTICE 'TEST 35 PASS: Final revision state';


    RAISE NOTICE '=========================================';
    RAISE NOTICE 'ALL 35 COMPREHENSIVE REVISION TESTS PASSED';
    RAISE NOTICE 'PERSISTENT REVISIONS VERIFIED';
    RAISE NOTICE 'NESTED TARGET INDEPENDENCE VERIFIED';
    RAISE NOTICE 'REVISION HISTORY PROTECTION VERIFIED';
    RAISE NOTICE 'TRANSACTION ATOMICITY VERIFIED';
    RAISE NOTICE 'AUDIT HISTORY PRESERVED';
    RAISE NOTICE 'ROLLING BACK ALL TEST RECORDS';
    RAISE NOTICE '=========================================';

END;
$test$;

ROLLBACK;
