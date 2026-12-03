SELECT
    n.nspname AS schema_name,
    COUNT(*) AS function_count
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname IN ('public', 'private')
AND p.prokind = 'f'
GROUP BY n.nspname;