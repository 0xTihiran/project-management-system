SELECT
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
AND p.proname IN (
    'get_activity_details',
    'create_activities',
    'update_activity',
    'move_activity',
    'preview_deletion',
    'delete_activity'
)
ORDER BY p.proname;