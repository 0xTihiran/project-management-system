SELECT
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE
    (
        n.nspname = 'public'
        AND p.proname = 'get_project_dashboard'
    )
    OR
    (
        n.nspname = 'private'
        AND p.proname = 'get_project_dashboard_activities'
    )
ORDER BY p.proname;