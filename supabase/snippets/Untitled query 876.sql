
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
          AND p.prosecdef
          AND p.prokind = 'f'
    ) AS public_security_definer_functions,

    (
        SELECT count(*)
        FROM pg_proc p
        JOIN pg_namespace n
            ON n.oid = p.pronamespace
        WHERE n.nspname = 'private'
          AND p.prokind = 'f'
    ) AS private_functions,

    (
        SELECT count(*)
        FROM pg_class c
        JOIN pg_namespace n
            ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relkind = 'r'
          AND NOT c.relrowsecurity
    ) AS public_tables_without_rls,

    (
        SELECT count(*)
        FROM pg_proc p
        JOIN pg_namespace n
            ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.prokind = 'f'
          AND p.proname IN (
              'get_project_report_eligibility',
              'preview_completed_project_report',
              'generate_completed_project_report',
              'get_project_report',
              'list_project_reports',
              'verify_project_report',
              'get_project_report_audit'
          )
    ) AS reporting_rpcs,

    (
        SELECT count(*)
        FROM pg_trigger t
        WHERE t.tgrelid =
            'public.project_reports'::regclass
          AND NOT t.tgisinternal
          AND t.tgenabled = 'O'
    ) AS active_report_triggers,

    (
        SELECT count(*)
        FROM pg_proc p
        JOIN pg_namespace n
            ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.proname IN (
              'get_project_report_eligibility',
              'preview_completed_project_report',
              'generate_completed_project_report',
              'get_project_report',
              'list_project_reports',
              'verify_project_report',
              'get_project_report_audit'
          )
          AND (
              has_function_privilege(
                  'anon', p.oid, 'EXECUTE'
              )
              OR has_function_privilege(
                  'authenticated', p.oid, 'EXECUTE'
              )
          )
    ) AS prematurely_accessible_reporting_rpcs;
