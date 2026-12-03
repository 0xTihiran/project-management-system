
SELECT
    t.tgname AS trigger_name,
    t.tgenabled AS trigger_status,
    pg_get_triggerdef(t.oid, true) AS trigger_definition,
    n.nspname AS function_schema,
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS function_definition
FROM pg_trigger t
JOIN pg_proc p
    ON p.oid = t.tgfoid
JOIN pg_namespace n
    ON n.oid = p.pronamespace
WHERE t.tgrelid =
    'public.custom_field_values'::regclass
AND NOT t.tgisinternal
ORDER BY t.tgname;
