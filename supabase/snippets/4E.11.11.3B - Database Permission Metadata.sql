
WITH

protected_tables AS (

    SELECT c.oid, n.nspname, c.relname, c.relrowsecurity

    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace

    WHERE (n.nspname, c.relname) IN (

        ('public', 'custom_field_definitions'),
        ('public', 'custom_field_values'),
        ('public', 'audit_logs'),

        ('private', 'custom_field_value_revisions'),
        ('private', 'custom_field_definition_revisions')

    )

),

protected_functions AS (

    SELECT p.oid, p.proname, p.prosecdef, p.proconfig

    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace

    WHERE n.nspname = 'public'

      AND p.proname IN (

          'remove_custom_field_value',
          'upsert_custom_field_value',
          'get_custom_field_values',
          'get_custom_field_definitions',
          'get_custom_field_definition_details',
          'create_custom_field_definition',
          'update_custom_field_definition'

      )

),

private_functions AS (

    SELECT p.oid, p.proname

    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace

    WHERE n.nspname = 'private'

      AND p.proname IN (

          'get_custom_field_value_revision',
          'get_custom_field_definition_revision',
          'record_custom_field_mutation_revision',
          'protect_custom_field_revision_history',
          'get_custom_field_value_snapshot',
          'get_custom_field_definition_snapshot',
          'validate_custom_field_value_removal',
          'build_custom_field_value_removal_response',
          'protect_custom_field_value'

      )

),

checks AS (

    SELECT
        1 AS test_no,
        'Both database roles exist' AS verification,
        (
            SELECT count(*)
            FROM pg_roles
            WHERE rolname IN ('anon', 'authenticated')
        ) = 2 AS passed

    UNION ALL

    SELECT
        2,
        'Neither role is superuser or bypasses RLS',
        NOT EXISTS (
            SELECT 1
            FROM pg_roles
            WHERE rolname IN ('anon', 'authenticated')
              AND (rolsuper OR rolbypassrls)
        )

    UNION ALL

    SELECT
        3,
        'All five protected tables exist',
        (SELECT count(*) FROM protected_tables) = 5

    UNION ALL

    SELECT
        4,
        'RLS enabled on protected tables',
        (
            SELECT count(*)
            FROM protected_tables
            WHERE relrowsecurity
        ) = 5

    UNION ALL

    SELECT
        5,
        'Anonymous table privileges denied',
        NOT EXISTS (

            SELECT 1
            FROM protected_tables t

            CROSS JOIN (
                VALUES
                    ('SELECT'),
                    ('INSERT'),
                    ('UPDATE'),
                    ('DELETE'),
                    ('TRUNCATE'),
                    ('REFERENCES'),
                    ('TRIGGER')
            ) AS a(privilege_name)

            WHERE has_table_privilege(
                'anon',
                t.oid,
                a.privilege_name
            )
        )

    UNION ALL

    SELECT
        6,
        'Authenticated table privileges denied',
        NOT EXISTS (

            SELECT 1
            FROM protected_tables t

            CROSS JOIN (
                VALUES
                    ('SELECT'),
                    ('INSERT'),
                    ('UPDATE'),
                    ('DELETE'),
                    ('TRUNCATE'),
                    ('REFERENCES'),
                    ('TRIGGER')
            ) AS a(privilege_name)

            WHERE has_table_privilege(
                'authenticated',
                t.oid,
                a.privilege_name
            )
        )

    UNION ALL

    SELECT
        7,
        'Private schema usage denied',
        NOT has_schema_privilege(
            'anon', 'private', 'USAGE'
        )
        AND NOT has_schema_privilege(
            'authenticated', 'private', 'USAGE'
        )

    UNION ALL

    SELECT
        8,
        'Private schema creation denied',
        NOT has_schema_privilege(
            'anon', 'private', 'CREATE'
        )
        AND NOT has_schema_privilege(
            'authenticated', 'private', 'CREATE'
        )

    UNION ALL

    SELECT
        9,
        'All seven protected RPCs installed',
        (SELECT count(*) FROM protected_functions) = 7

    UNION ALL

    SELECT
        10,
        'Protected RPC execution denied',
        NOT EXISTS (

            SELECT 1
            FROM protected_functions f

            CROSS JOIN (
                VALUES ('anon'), ('authenticated')
            ) AS r(role_name)

            WHERE has_function_privilege(
                r.role_name,
                f.oid,
                'EXECUTE'
            )
        )

    UNION ALL

    SELECT
        11,
        'All nine private helpers installed and restricted',
        (SELECT count(*) FROM private_functions) = 9

        AND NOT EXISTS (

            SELECT 1
            FROM private_functions f

            CROSS JOIN (
                VALUES ('anon'), ('authenticated')
            ) AS r(role_name)

            WHERE has_function_privilege(
                r.role_name,
                f.oid,
                'EXECUTE'
            )
        )

    UNION ALL

    SELECT
        12,
        'Protected RPCs use secure execution configuration',
        (
            SELECT count(*)
            FROM protected_functions f
            WHERE f.prosecdef

              AND EXISTS (
                  SELECT 1
                  FROM unnest(f.proconfig) AS c(setting)
                  WHERE c.setting IN (
                      'search_path=""',
                      'search_path='
                  )
              )
        ) = 7

)

SELECT
    test_no,
    verification,
    CASE
        WHEN passed IS TRUE THEN 'PASS'
        ELSE 'FAIL'
    END AS result

FROM checks
ORDER BY test_no;
