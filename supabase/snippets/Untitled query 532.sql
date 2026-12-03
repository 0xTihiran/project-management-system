
SELECT
    a.action_type,
    a.reason,
    a.before_data -> 'field_value' AS previous_value,
    a.after_data -> 'field_value' AS new_value,
    a.performed_by_name,
    a.performed_at
FROM public.audit_logs a
WHERE a.project_id =
    'e34ca469-2eda-4c14-90f5-990925a1c239'::uuid
AND a.entity_type = 'custom_field'
ORDER BY a.performed_at;
