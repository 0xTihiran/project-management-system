
SELECT
    n.nspname AS schema_name,
    c.relname AS table_name,
    c.relrowsecurity AS rls_enabled,

    has_table_privilege(
        'anon', c.oid, 'SELECT'
    ) AS anonymous_can_read,

    has_table_privilege(
        'authenticated', c.oid, 'SELECT'
    ) AS authenticated_can_read,

    has_table_privilege(
        'authenticated', c.oid, 'INSERT'
    ) AS authenticated_can_insert,

    has_table_privilege(
        'authenticated', c.oid, 'UPDATE'
    ) AS authenticated_can_update,

    has_table_privilege(
        'authenticated', c.oid, 'DELETE'
    ) AS authenticated_can_delete

FROM pg_class c

JOIN pg_namespace n
    ON n.oid = c.relnamespace

WHERE n.nspname = 'private'

AND c.relname IN (
    'custom_field_value_revisions',
    'custom_field_definition_revisions'
)

ORDER BY c.relname;
