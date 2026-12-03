
WITH checks AS (

    SELECT
        1 AS test_no,
        'Migration count' AS verification,
        (
            SELECT count(*)
            FROM supabase_migrations.schema_migrations
        ) = 50 AS passed

    UNION ALL

    SELECT
        2,
        'Both revision tables installed',
        (
            SELECT count(*)
            FROM pg_tables
            WHERE schemaname = 'private'
              AND tablename IN (
                  'custom_field_value_revisions',
                  'custom_field_definition_revisions'
              )
        ) = 2

    UNION ALL

    SELECT
        3,
        'All six revision functions installed',
        (
            SELECT count(*)
            FROM pg_proc p
            JOIN pg_namespace n
                ON n.oid = p.pronamespace
            WHERE n.nspname = 'private'
              AND p.proname IN (
                  'get_custom_field_value_revision',
                  'get_custom_field_definition_revision',
                  'record_custom_field_mutation_revision',
                  'protect_custom_field_revision_history',
                  'get_custom_field_value_snapshot',
                  'get_custom_field_definition_snapshot'
              )
        ) = 6

    UNION ALL

    SELECT
        4,
        'All five revision triggers enabled',
        (
            SELECT count(*)
            FROM pg_trigger
            WHERE NOT tgisinternal
              AND tgenabled = 'O'
              AND tgname IN (
                  'trg_20_custom_field_mutation_revision',
                  'trg_protect_cf_value_revisions',
                  'trg_protect_cf_definition_revisions',
                  'trg_protect_cf_value_revision_truncate',
                  'trg_protect_cf_definition_revision_truncate'
              )
        ) = 5

    UNION ALL

    SELECT
        5,
        'RLS enabled on both revision tables',
        (
            SELECT count(*)
            FROM pg_class c
            JOIN pg_namespace n
                ON n.oid = c.relnamespace
            WHERE n.nspname = 'private'
              AND c.relname IN (
                  'custom_field_value_revisions',
                  'custom_field_definition_revisions'
              )
              AND c.relrowsecurity
        ) = 2

    UNION ALL

    SELECT
        6,
        'Anonymous and authenticated table access denied',
        NOT EXISTS (
            SELECT 1
            FROM pg_class c
            JOIN pg_namespace n
                ON n.oid = c.relnamespace
            CROSS JOIN (
                VALUES ('anon'), ('authenticated')
            ) AS r(role_name)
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
            WHERE n.nspname = 'private'
              AND c.relname IN (
                  'custom_field_value_revisions',
                  'custom_field_definition_revisions'
              )
              AND has_table_privilege(
                  r.role_name,
                  c.oid,
                  a.privilege_name
              )
        )

    UNION ALL

    SELECT
        7,
        'Existing saved values have revisions',
        NOT EXISTS (
            SELECT 1
            FROM public.custom_field_values v
            WHERE private.get_custom_field_value_revision(
                v.project_id,
                v.activity_id,
                v.field_definition_id
            ) < 1
        )

    UNION ALL

    SELECT
        8,
        'Value snapshot includes mutation revision',
        strpos(
            pg_get_functiondef(
                'private.get_custom_field_value_snapshot(uuid,uuid,uuid)'
                ::regprocedure
            ),
            'private.get_custom_field_value_revision('
        ) > 0

    UNION ALL

    SELECT
        9,
        'Definition snapshot includes mutation revision',
        strpos(
            pg_get_functiondef(
                'private.get_custom_field_definition_snapshot(uuid,uuid)'
                ::regprocedure
            ),
            'private.get_custom_field_definition_revision('
        ) > 0

    UNION ALL

    SELECT
        10,
        'Private revision function execution denied',
        NOT EXISTS (
            SELECT 1
            FROM pg_proc p
            JOIN pg_namespace n
                ON n.oid = p.pronamespace
            CROSS JOIN (
                VALUES ('anon'), ('authenticated')
            ) AS r(role_name)
            WHERE n.nspname = 'private'
              AND p.proname IN (
                  'get_custom_field_value_revision',
                  'get_custom_field_definition_revision',
                  'record_custom_field_mutation_revision',
                  'protect_custom_field_revision_history',
                  'get_custom_field_value_snapshot',
                  'get_custom_field_definition_snapshot'
              )
              AND has_function_privilege(
                  r.role_name,
                  p.oid,
                  'EXECUTE'
              )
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
