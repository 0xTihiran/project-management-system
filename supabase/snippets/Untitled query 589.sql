
SELECT
    p.project_code,
    d.field_key,
    v.field_value,
    v.updated_by,
    u.email AS updated_by_email,
    v.updated_at
FROM public.custom_field_values v
JOIN public.projects p
    ON p.id = v.project_id
JOIN public.custom_field_definitions d
    ON d.id = v.field_definition_id
LEFT JOIN auth.users u
    ON u.id = v.updated_by
WHERE p.project_code = 'CF-CONCURRENCY-001'
  AND p.is_deleted = false
  AND d.field_key = 'concurrent_reference'
  AND v.activity_id IS NULL;
