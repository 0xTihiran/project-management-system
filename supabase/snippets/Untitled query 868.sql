
SELECT
    (
        SELECT count(*)
        FROM public.projects
        WHERE project_code LIKE 'CF-REMOVE-COMP-%'
    ) AS remaining_test_projects,

    (
        SELECT count(*)
        FROM public.audit_logs
        WHERE reason LIKE 'Removal comprehensive:%'
    ) AS remaining_test_audits,

    (
        SELECT count(*)
        FROM public.attachments
        WHERE original_file_name =
            'removal-comprehensive-evidence.pdf'
    ) AS remaining_test_attachments,

    (
        SELECT count(*)
        FROM supabase_migrations.schema_migrations
    ) AS migration_count;
