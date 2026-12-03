
WITH checks AS (

    SELECT
        45 AS test_no,
        'No PUBLIC private schema privileges' AS verification,

        NOT EXISTS (

            SELECT 1

            FROM pg_namespace n

            CROSS JOIN LATERAL aclexplode(
                coalesce(
                    n.nspacl,
                    acldefault('n', n.nspowner)
                )
            ) a

            WHERE n.nspname = 'private'
              AND a.grantee = 0

        ) AS passed

    UNION ALL

    SELECT
        46,
        'No PUBLIC custom field table privileges',

        NOT EXISTS (

            SELECT 1

            FROM pg_class c
            JOIN pg_namespace n
                ON n.oid = c.relnamespace

            CROSS JOIN LATERAL aclexplode(
                coalesce(
                    c.relacl,
                    acldefault('r', c.relowner)
                )
            ) a

            WHERE n.nspname = 'public'

              AND c.relname IN (
                  'custom_field_values',
                  'custom_field_definitions'
              )

              AND a.grantee = 0

        )

    UNION ALL

    SELECT
        47,
        'No PUBLIC revision table privileges',

        NOT EXISTS (

            SELECT 1

            FROM pg_class c
            JOIN pg_namespace n
                ON n.oid = c.relnamespace

            CROSS JOIN LATERAL aclexplode(
                coalesce(
                    c.relacl,
                    acldefault('r', c.relowner)
                )
            ) a

            WHERE n.nspname = 'private'

              AND c.relname IN (
                  'custom_field_value_revisions',
                  'custom_field_definition_revisions'
              )

              AND a.grantee = 0

        )

    UNION ALL

    SELECT
        48,
        'No PUBLIC Audit History privileges',

        NOT EXISTS (

            SELECT 1

            FROM pg_class c
            JOIN pg_namespace n
                ON n.oid = c.relnamespace

            CROSS JOIN LATERAL aclexplode(
                coalesce(
                    c.relacl,
                    acldefault('r', c.relowner)
                )
            ) a

            WHERE n.nspname = 'public'
              AND c.relname = 'audit_logs'
              AND a.grantee = 0

        )

    UNION ALL

    SELECT
        49,
        'No PUBLIC protected RPC execution grants',

        NOT EXISTS (

            SELECT 1

            FROM pg_proc p
            JOIN pg_namespace n
                ON n.oid = p.pronamespace

            CROSS JOIN LATERAL aclexplode(
                coalesce(
                    p.proacl,
                    acldefault('f', p.proowner)
                )
            ) a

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

              AND a.grantee = 0
              AND a.privilege_type = 'EXECUTE'

        )

    UNION ALL

    SELECT
        50,
        'No PUBLIC private revision helper execution grants',

        NOT EXISTS (

            SELECT 1

            FROM pg_proc p
            JOIN pg_namespace n
                ON n.oid = p.pronamespace

            CROSS JOIN LATERAL aclexplode(
                coalesce(
                    p.proacl,
                    acldefault('f', p.proowner)
                )
            ) a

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

              AND a.grantee = 0
              AND a.privilege_type = 'EXECUTE'

        )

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
