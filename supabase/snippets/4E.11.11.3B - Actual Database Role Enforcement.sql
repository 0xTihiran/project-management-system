
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_role text;
    v_case record;

    v_test integer := 12;

    v_denied boolean;
    v_error_state text;

BEGIN

    SELECT p.id INTO STRICT v_pm

    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id

    WHERE u.email = 'pm.test@example.com'
      AND p.role = 'project_manager'
      AND p.is_active = true;


    -- Test each actual PostgreSQL role.

    FOREACH v_role IN ARRAY
        ARRAY['anon', 'authenticated']

    LOOP

        -- Configure the matching JWT context.

        PERFORM set_config(

            'request.jwt.claim.sub',

            CASE
                WHEN v_role = 'authenticated'
                THEN v_pm::text
                ELSE ''
            END,

            true

        );

        PERFORM set_config(

            'request.jwt.claims',

            CASE

                WHEN v_role = 'authenticated'

                THEN jsonb_build_object(
                    'sub', v_pm,
                    'role', 'authenticated'
                )::text

                ELSE '{"role":"anon"}'

            END,

            true

        );


        -- Switch actual PostgreSQL execution role.

        EXECUTE format(
            'SET LOCAL ROLE %I',
            v_role
        );

        IF current_user::text
            IS DISTINCT FROM v_role

        THEN
            RAISE EXCEPTION
                'Role switching failed: %',
                v_role;
        END IF;


        IF v_role = 'authenticated'
           AND auth.uid() IS DISTINCT FROM v_pm

        THEN
            RAISE EXCEPTION
                'Authenticated identity verification failed';
        END IF;


        RAISE NOTICE
            'Testing actual PostgreSQL role: %',
            current_user;


        FOR v_case IN

            SELECT *
            FROM (

                VALUES

                (
                    'Direct custom field definition read',

                    'SELECT count(*)
                     FROM public.custom_field_definitions'
                ),

                (
                    'Direct custom field value read',

                    'SELECT count(*)
                     FROM public.custom_field_values'
                ),

                (
                    'Direct custom field value update',

                    'UPDATE public.custom_field_values
                     SET field_value = ''"blocked"''::jsonb
                     WHERE false'
                ),

                (
                    'Direct custom field value deletion',

                    'DELETE FROM public.custom_field_values
                     WHERE false'
                ),

                (
                    'Direct target revision read',

                    'SELECT count(*)
                     FROM private.custom_field_value_revisions'
                ),

                (
                    'Direct aggregate revision update',

                    'UPDATE private.custom_field_definition_revisions
                     SET revision = revision + 1
                     WHERE false'
                ),

                (
                    'Direct Audit History read',

                    'SELECT count(*)
                     FROM public.audit_logs'
                ),

                (
                    'Direct Audit History deletion',

                    'DELETE FROM public.audit_logs
                     WHERE false'
                ),

                (
                    'Private revision helper execution',

                    'SELECT private.get_custom_field_value_revision(
                        NULL::uuid,
                        NULL::uuid,
                        NULL::uuid
                    )'
                )

            ) AS cases(test_name, statement)

        LOOP

            v_test := v_test + 1;
            v_denied := false;
            v_error_state := NULL;

            BEGIN

                EXECUTE v_case.statement;

            EXCEPTION

                WHEN SQLSTATE '42501' THEN

                    v_denied := true;

                    GET STACKED DIAGNOSTICS
                        v_error_state = RETURNED_SQLSTATE;

            END;


            IF NOT v_denied THEN

                RAISE EXCEPTION
                    'TEST % FAIL: Role % unexpectedly permitted %',
                    v_test,
                    v_role,
                    v_case.test_name;

            END IF;


            RAISE NOTICE
                'TEST % PASS: [%] % denied (%)',
                v_test,
                v_role,
                v_case.test_name,
                v_error_state;

        END LOOP;


        -- Restore privileged testing role.

        EXECUTE 'RESET ROLE';

    END LOOP;


    IF v_test <> 30 THEN

        RAISE EXCEPTION
            'Unexpected final test number: %',
            v_test;

    END IF;


    RAISE NOTICE '=====================================';
    RAISE NOTICE 'ALL 18 ACTUAL ROLE TESTS PASSED';
    RAISE NOTICE 'ANONYMOUS DIRECT ACCESS DENIED';
    RAISE NOTICE 'AUTHENTICATED DIRECT ACCESS DENIED';
    RAISE NOTICE 'PRIVATE REVISION ACCESS DENIED';
    RAISE NOTICE 'AUDIT HISTORY ACCESS DENIED';
    RAISE NOTICE '=====================================';

END;
$test$;

ROLLBACK;
