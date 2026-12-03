
SELECT
    n.nspname AS schema_name,
    p.proname AS function_name,
    p.prosecdef AS security_definer,

    CASE p.provolatile
        WHEN 'i' THEN 'IMMUTABLE'
        WHEN 's' THEN 'STABLE'
        WHEN 'v' THEN 'VOLATILE'
    END AS volatility

FROM pg_proc p

JOIN pg_namespace n
    ON n.oid = p.pronamespace

WHERE n.nspname = 'private'

AND p.proname IN (

    'get_custom_field_value_revision',

    'get_custom_field_definition_revision',

    'record_custom_field_mutation_revision',

    'protect_custom_field_revision_history',

    'get_custom_field_value_snapshot',

    'get_custom_field_definition_snapshot'

)

ORDER BY p.proname;
