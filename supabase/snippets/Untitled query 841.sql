SELECT
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
AND p.proname IN (
    'get_project_team',
    'get_assignable_project_users',
    'assign_project_member',
    'remove_project_member'
)
ORDER BY p.proname;