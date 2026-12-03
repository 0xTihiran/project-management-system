SELECT
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
AND p.proname IN (
    'get_project_reminder_settings',
    'update_project_reminder_settings',
    'get_deadline_notification_preference',
    'update_deadline_notification_preference',
    'get_deadline_notifications',
    'dismiss_deadline_notification'
)
ORDER BY p.proname;