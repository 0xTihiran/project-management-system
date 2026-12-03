
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_role text;
    v_case record;

    v_test integer := 30;
    v_denied boolean;

BEGIN

    SELECT p.id INTO STRICT v_pm

    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id

    WHERE u.email = 'pm.test@example.com'
      AND p.is_active = true
      AND p.role = 'project_manager';


    FOREACH v_role IN ARRAY
        ARRAY['anon', 'authenticated']

    LOOP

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


        EXECUTE format(
            'SET LOCAL ROLE %I',
            v_role
        );


        IF current_user::text
            IS DISTINCT FROM v_role

        THEN
            RAISE EXCEPTION 'Role switching failed';
        END IF;


        FOR v_case IN

            SELECT *

            FROM (

                VALUES

                (
                    'remove_custom_field_value',

                    'public.remove_custom_field_value(
                        uuid,uuid,uuid,text,text
                    )',

                    'SELECT public.remove_custom_field_value(
                        NULL::uuid,
                        NULL::uuid,
                        NULL::uuid,
                        NULL::text,
                        NULL::text
                    )'
                ),

                (
                    'upsert_custom_field_value',

                    'public.upsert_custom_field_value(
                        uuid,uuid,uuid,jsonb,text,text
                    )',

                    'SELECT public.upsert_custom_field_value(
                        NULL::uuid,
                        NULL::uuid,
                        NULL::uuid,
                        NULL::jsonb,
                        NULL::text,
                        NULL::text
                    )'
                ),

                (
                    'get_custom_field_values',

                    'public.get_custom_field_values(
                        uuid,uuid
                    )',

                    'SELECT public.get_custom_field_values(
                        NULL::uuid,
                        NULL::uuid
                    )'
                ),

                (
                    'get_custom_field_definitions',

                    'public.get_custom_field_definitions(
                        uuid,boolean
                    )',

                    'SELECT public.get_custom_field_definitions(
                        NULL::uuid,
                        false
                    )'
                ),

                (
                    'get_custom_field_definition_details',

                    'public.get_custom_field_definition_details(
                        uuid,uuid
                    )',

                    'SELECT public.get_custom_field_definition_details(
                        NULL::uuid,
                        NULL::uuid
                    )'
                ),

                (
                    'create_custom_field_definition',

                    'public.create_custom_field_definition(
                        uuid,jsonb,jsonb,text,text
                    )',

                    'SELECT public.create_custom_field_definition(
                        NULL::uuid,
                        NULL::jsonb,
                        NULL::jsonb,
                        NULL::text,
                        NULL::text
                    )'
                ),

                (
                    'update_custom_field_definition',

                    'public.update_custom_field_definition(
                        uuid,uuid,jsonb,text,text
                    )',

                    'SELECT public.update_custom_field_definition(
                        NULL::uuid,
                        NULL::uuid,
                        NULL::jsonb,
                        NULL::text,
                        NULL::text
                    )'
                )

            ) AS cases(
                function_name,
                function_signature,
                statement
            )

        LOOP

            v_test := v_test + 1;
            v_denied := false;


            -- Confirm effective execution privilege is absent.

            IF has_function_privilege(

                current_user,

                v_case.function_signature::regprocedure,

                'EXECUTE'

            ) THEN

                RAISE EXCEPTION
                    'TEST % FAIL: Unexpected EXECUTE grant on %',
                    v_test,
                    v_case.function_name;

            END IF;


            -- Attempt actual execution.

            BEGIN

                EXECUTE v_case.statement;

            EXCEPTION

                WHEN SQLSTATE '42501' THEN
                    v_denied := true;

            END;


            IF NOT v_denied THEN

                RAISE EXCEPTION
                    'TEST % FAIL: RPC execution not denied',
                    v_test;

            END IF;


            RAISE NOTICE
                'TEST % PASS: [%] RPC % denied',
                v_test,
                v_role,
                v_case.function_name;

        END LOOP;


        EXECUTE 'RESET ROLE';

    END LOOP;


    IF v_test <> 44 THEN

        RAISE EXCEPTION
            'Unexpected final test number: %',
            v_test;

    END IF;


    RAISE NOTICE '=====================================';
    RAISE NOTICE 'ALL 14 RPC PERMISSION TESTS PASSED';
    RAISE NOTICE 'NO PREMATURE RPC ACCESS GRANTS';
    RAISE NOTICE '=====================================';

END;
$test$;

ROLLBACK;
