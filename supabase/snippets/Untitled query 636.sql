
SELECT

    (
        SELECT count(*)
        FROM supabase_migrations.schema_migrations
    ) AS migration_count,

    to_regprocedure(
        'public.deactivate_custom_field_definition(uuid,uuid,text,text)'
    ) IS NOT NULL AS function_installed,

    (
        SELECT prosecdef
        FROM pg_proc
        WHERE oid = to_regprocedure(
            'public.deactivate_custom_field_definition(uuid,uuid,text,text)'
        )
    ) AS security_definer,

    has_function_privilege(
        'anon',
        'public.deactivate_custom_field_definition(uuid,uuid,text,text)',
        'EXECUTE'
    ) AS anon_execute,

    has_function_privilege(
        'authenticated',
        'public.deactivate_custom_field_definition(uuid,uuid,text,text)',
        'EXECUTE'
    ) AS authenticated_execute;
