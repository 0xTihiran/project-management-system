SELECT
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
AND p.proname IN (
    'get_project_details',
    'update_project',
    'get_project_activities',
    'get_project_dashboard'
)
ORDER BY p.proname;