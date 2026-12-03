SELECT
    n.nspname AS schema_name,
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname IN ('public', 'private')
AND p.prokind = 'f'
AND (
    p.proname IN (
        'create_activities',
        'initialize_custom_field_values',
        'validate_custom_field_input',
        'get_custom_field_definitions',
        'create_custom_field_definition',
        'update_custom_field_definition',
        'prepare_attachment_upload',
        'finalize_attachment_upload'
    )
    OR p.proname LIKE '%activity_tree%'
    OR p.proname LIKE '%required_custom%'
)
ORDER BY n.nspname, p.proname;