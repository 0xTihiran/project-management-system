
BEGIN;


-- Temporary verification objects.
-- These are removed by the final ROLLBACK.

CREATE TABLE public.pms_security_probe_table (
    id integer
);

CREATE SEQUENCE private.pms_security_probe_sequence;

CREATE FUNCTION public.pms_security_probe_function()
RETURNS integer
LANGUAGE sql
AS $probe$
    SELECT 1;
$probe$;


DO $test$
DECLARE

    v_role text;

    v_table text;

    v_function record;

    v_privilege text;

    v_roles text[] :=
        ARRAY['anon', 'authenticated'];

    v_tables text[] := ARRAY[

        'profiles',

        'projects',

        'project_members',

        'activities',

        'planned_baselines',

        'activity_dependencies',

        'project_reminder_settings',

        'notification_dismissals',

        'attachments',

        'custom_field_definitions',

        'custom_field_values',

        'user_preferences',

        'project_closure_details',

        'audit_logs',

        'project_reports'

    ];

BEGIN

    -- TEST 01: Schema access restrictions.

    FOREACH v_role IN ARRAY v_roles
    LOOP

        IF has_schema_privilege(
            v_role, 'private', 'USAGE'
        )

        OR has_schema_privilege(
            v_role, 'private', 'CREATE'
        )

        OR has_schema_privilege(
            v_role, 'public', 'CREATE'
        )

        OR NOT has_schema_privilege(
            v_role, 'public', 'USAGE'
        )

        THEN

            RAISE EXCEPTION
                'TEST 01 FAIL: Schema privileges for %',
                v_role;

        END IF;

    END LOOP;

    RAISE NOTICE
        'TEST 01 PASS: Schema isolation';


    -- TEST 02: RLS on all application tables.

    FOREACH v_table IN ARRAY v_tables
    LOOP

        IF NOT EXISTS (

            SELECT 1

            FROM pg_class c

            JOIN pg_namespace n
                ON n.oid = c.relnamespace

            WHERE n.nspname = 'public'

              AND c.relname = v_table

              AND c.relkind = 'r'

              AND c.relrowsecurity

        )

        THEN

            RAISE EXCEPTION
                'TEST 02 FAIL: RLS missing on %',
                v_table;

        END IF;

    END LOOP;

    RAISE NOTICE
        'TEST 02 PASS: Application table RLS';


    -- TEST 03: Direct table access restrictions.
    --
    -- Include column-level privilege checks.

    FOREACH v_role IN ARRAY v_roles
    LOOP

        FOREACH v_table IN ARRAY v_tables
        LOOP

            FOREACH v_privilege IN ARRAY ARRAY[

                'SELECT',

                'INSERT',

                'UPDATE',

                'DELETE',

                'TRUNCATE',

                'REFERENCES',

                'TRIGGER'

            ]
            LOOP

                IF has_table_privilege(

                    v_role,

                    format('public.%I', v_table),

                    v_privilege

                )

                THEN

                    RAISE EXCEPTION
                        'TEST 03 FAIL: % has % on %',
                        v_role,
                        v_privilege,
                        v_table;

                END IF;

            END LOOP;


            IF has_any_column_privilege(

                v_role,

                format('public.%I', v_table),

                'SELECT, INSERT, UPDATE, REFERENCES'

            )

            THEN

                RAISE EXCEPTION
                    'TEST 03 FAIL: Column privileges on % for %',
                    v_table,
                    v_role;

            END IF;

        END LOOP;

    END LOOP;

    RAISE NOTICE
        'TEST 03 PASS: Direct application table restrictions';


    -- TEST 04: Private function execution restrictions.

    FOR v_function IN

        SELECT p.oid, p.proname

        FROM pg_proc p

        JOIN pg_namespace n
            ON n.oid = p.pronamespace

        WHERE n.nspname = 'private'

          AND p.prokind = 'f'

    LOOP

        FOREACH v_role IN ARRAY v_roles
        LOOP

            IF has_function_privilege(

                v_role,

                v_function.oid,

                'EXECUTE'

            )

            THEN

                RAISE EXCEPTION
                    'TEST 04 FAIL: % can execute private function %',
                    v_role,
                    v_function.proname;

            END IF;

        END LOOP;

    END LOOP;

    RAISE NOTICE
        'TEST 04 PASS: Private function restrictions';


    -- TEST 05: Public security-definer RPC restrictions.

    FOR v_function IN

        SELECT p.oid, p.proname

        FROM pg_proc p

        JOIN pg_namespace n
            ON n.oid = p.pronamespace

        WHERE n.nspname = 'public'

          AND p.prokind = 'f'

          AND p.prosecdef

          AND NOT EXISTS (

              SELECT 1

              FROM pg_depend d

              WHERE d.classid =
                  'pg_proc'::regclass

                AND d.objid = p.oid

                AND d.refclassid =
                    'pg_extension'::regclass

                AND d.deptype = 'e'

          )

    LOOP

        FOREACH v_role IN ARRAY v_roles
        LOOP

            IF has_function_privilege(

                v_role,

                v_function.oid,

                'EXECUTE'

            )

            THEN

                RAISE EXCEPTION
                    'TEST 05 FAIL: Premature execution grant on % for %',
                    v_function.proname,
                    v_role;

            END IF;

        END LOOP;

    END LOOP;

    RAISE NOTICE
        'TEST 05 PASS: Public RPC restrictions';


    -- TEST 06: Private table and sequence restrictions.

    IF EXISTS (

        SELECT 1

        FROM pg_class c

        JOIN pg_namespace n
            ON n.oid = c.relnamespace

        CROSS JOIN unnest(v_roles) r(role_name)

        WHERE n.nspname = 'private'

          AND c.relkind IN ('r', 'p')

          AND (

              has_table_privilege(

                  r.role_name,

                  c.oid,

                  'SELECT, INSERT, UPDATE, DELETE,
                   TRUNCATE, REFERENCES, TRIGGER'

              )

              OR has_any_column_privilege(

                  r.role_name,

                  c.oid,

                  'SELECT, INSERT, UPDATE, REFERENCES'

              )

          )

    )

    OR EXISTS (

        SELECT 1

        FROM pg_class c

        JOIN pg_namespace n
            ON n.oid = c.relnamespace

        CROSS JOIN unnest(v_roles) r(role_name)

        WHERE n.nspname = 'private'

          AND c.relkind = 'S'

          AND has_sequence_privilege(

              r.role_name,

              c.oid,

              'USAGE, SELECT, UPDATE'

          )

    )

    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Private object privileges';

    END IF;

    RAISE NOTICE
        'TEST 06 PASS: Private object restrictions';


    -- TEST 07: Default privileges on newly created objects.

    FOREACH v_role IN ARRAY v_roles
    LOOP

        IF has_table_privilege(

            v_role,

            'public.pms_security_probe_table',

            'SELECT, INSERT, UPDATE, DELETE,
             TRUNCATE, REFERENCES, TRIGGER'

        )

        OR has_function_privilege(

            v_role,

            'public.pms_security_probe_function()',

            'EXECUTE'

        )

        OR has_sequence_privilege(

            v_role,

            'private.pms_security_probe_sequence',

            'USAGE, SELECT, UPDATE'

        )

        THEN

            RAISE EXCEPTION
                'TEST 07 FAIL: Default privileges for %',
                v_role;

        END IF;

    END LOOP;

    RAISE NOTICE
        'TEST 07 PASS: Default privilege protection';


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 7 DATABASE SECURITY FOUNDATION CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$test$;

ROLLBACK;
