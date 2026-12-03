
SELECT
    n.nspname AS schema_name,
    p.proname AS function_name,
    pg_get_function_identity_arguments(p.oid)
        AS arguments,
    p.prosecdef AS security_definer,
    CASE p.provolatile
        WHEN 'i' THEN 'IMMUTABLE'
        WHEN 's' THEN 'STABLE'
        WHEN 'v' THEN 'VOLATILE'
    END AS volatility
FROM pg_proc p
JOIN pg_namespace n
    ON n.oid = p.pronamespace
WHERE
    (
        n.nspname = 'private'
        AND p.proname IN (
            'protect_custom_field_value',
            'validate_custom_field_value_removal',
            'build_custom_field_value_removal_response'
        )
    )
    OR
    (
        n.nspname = 'public'
        AND p.proname = 'remove_custom_field_value'
    )
ORDER BY n.nspname, p.proname;
