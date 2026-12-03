
SELECT
    has_function_privilege(
        'anon',
        'public.remove_custom_field_value(uuid,uuid,uuid,text,text)',
        'EXECUTE'
    ) AS anonymous_can_execute,

    has_function_privilege(
        'authenticated',
        'public.remove_custom_field_value(uuid,uuid,uuid,text,text)',
        'EXECUTE'
    ) AS authenticated_can_execute;
