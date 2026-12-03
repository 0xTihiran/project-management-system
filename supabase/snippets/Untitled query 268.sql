SELECT
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
AND p.proname IN (
    'get_custom_field_definitions',
    'get_custom_field_values',
    'get_custom_field_definition_details',
    'create_custom_field_definition',
    'update_custom_field_definition',
    'upsert_custom_field_value',
    'remove_custom_field_value',
    'deactivate_custom_field_definition'
)
ORDER BY p.proname;