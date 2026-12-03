
SELECT

    (
        SELECT count(*)
        FROM supabase_migrations.schema_migrations
    ) AS applied_migrations,

    (
        SELECT count(*)
        FROM information_schema.tables
        WHERE table_schema = 'public'
          AND table_type = 'BASE TABLE'
    ) AS public_tables,

    (
        SELECT count(*)
        FROM pg_proc p
        JOIN pg_namespace n
            ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.prosecdef = true
    ) AS public_security_definer_functions,

    (
        SELECT count(*)
        FROM pg_proc p
        JOIN pg_namespace n
            ON n.oid = p.pronamespace
        WHERE n.nspname = 'private'
    ) AS private_functions,

    (
        SELECT count(*)
        FROM pg_class c
        JOIN pg_namespace n
            ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relkind = 'r'
          AND c.relrowsecurity = false
    ) AS public_tables_without_rls;
