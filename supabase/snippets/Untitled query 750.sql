
SELECT
    c.relname AS table_name,
    t.tgname AS trigger_name,
    t.tgdeferrable AS is_deferrable,
    t.tginitdeferred AS initially_deferred,
    t.tgenabled = 'O' AS enabled
FROM pg_trigger t
JOIN pg_class c
    ON c.oid = t.tgrelid
JOIN pg_namespace n
    ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND t.tgname IN (
      'trg_required_fields_project',
      'trg_required_fields_activity',
      'trg_required_fields_definition',
      'trg_required_fields_value',
      'trg_required_fields_attachment'
  )
ORDER BY c.relname;
