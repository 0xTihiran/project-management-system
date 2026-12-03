SELECT
    n.nspname AS schema_name,
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
AND p.prokind = 'f'
AND p.proname IN (
    'get_my_profile',
    'update_my_profile',
    'get_my_preferences',
    'update_my_preferences',
    'get_current_user_context',
    'get_deadline_notification_preference',
    'update_deadline_notification_preference'
)
ORDER BY p.proname;