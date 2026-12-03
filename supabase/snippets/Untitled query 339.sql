SELECT
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE
    (
        n.nspname = 'public'
        AND p.proname = 'create_project'
    )
    OR
    (
        n.nspname = 'private'
        AND p.proname IN (
            'insert_activity_tree',
            'initialize_project_team',
            'initialize_project_reminders',
            'initialize_custom_field_definitions',
            'initialize_custom_field_values'
        )
    )
ORDER BY n.nspname, p.proname;