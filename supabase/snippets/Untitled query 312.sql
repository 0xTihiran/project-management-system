SELECT
    n.nspname AS schema_name,
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
AND p.proname IN (
    'get_project_completion_eligibility',
    'complete_project',
    'get_project_closure_details',
    'update_project_closure_details'
)
ORDER BY p.proname;