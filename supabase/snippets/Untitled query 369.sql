
SELECT
    (
        SELECT count(*)
        FROM public.projects
        WHERE project_code LIKE 'CF-FINAL-%'
    ) AS remaining_test_projects,

    (
        SELECT count(*)
        FROM public.audit_logs
        WHERE reason LIKE 'Final regression:%'
    ) AS remaining_test_audits,

    (
        SELECT count(*)
        FROM public.attachments
        WHERE original_file_name =
            'regression-evidence.pdf'
    ) AS remaining_test_attachments,

    (
        SELECT count(*)
        FROM supabase_migrations.schema_migrations
    ) AS migration_count;
