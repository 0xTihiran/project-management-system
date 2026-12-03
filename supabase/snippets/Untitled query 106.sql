
SELECT
    (
        SELECT count(*)
        FROM public.projects
        WHERE project_code LIKE 'CF-REMOVE-PRELIM-%'
    ) AS remaining_test_projects,

    (
        SELECT count(*)
        FROM public.audit_logs
        WHERE reason LIKE 'Removal preliminary:%'
    ) AS remaining_test_audits,

    (
        SELECT count(*)
        FROM supabase_migrations.schema_migrations
    ) AS migration_count;
