SELECT
    n.nspname AS schema_name,
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE
    (n.nspname = 'public'
        AND p.proname IN (
            'preview_deletion',
            'delete_project'
        ))
    OR
    (n.nspname = 'private'
        AND p.proname = 'get_deletion_snapshot')
ORDER BY n.nspname, p.proname;