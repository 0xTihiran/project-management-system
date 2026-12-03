SELECT
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE
    (
        n.nspname = 'private'
        AND p.proname IN (
            'build_custom_field_value_response',
            'get_custom_field_creation_snapshot'
        )
    )
    OR
    (
        n.nspname = 'public'
        AND p.proname LIKE '%custom_field%'
        AND p.proname LIKE '%creation%'
    )
ORDER BY p.proname;