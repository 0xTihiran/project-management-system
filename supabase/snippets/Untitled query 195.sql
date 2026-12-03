SELECT
    n.nspname AS schema_name,
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE p.prokind = 'f'
AND (
    (
        n.nspname = 'public'
        AND p.proname IN (
            'list_audit_history',
            'get_audit_entry',
            'list_audit_projects',
            'get_audit_project_details'
        )
    )
    OR
    (
        n.nspname = 'private'
        AND p.proname LIKE '%audit%'
    )
)
ORDER BY n.nspname, p.proname;