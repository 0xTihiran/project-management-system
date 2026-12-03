
SELECT

    (
        SELECT count(*)
        FROM public.projects
        WHERE project_code LIKE 'CF-AUTH-A-%'
           OR project_code LIKE 'CF-AUTH-B-%'
           OR project_code LIKE 'CF-AUTH-C-%'
    ) AS remaining_test_projects,

    (
        SELECT count(*)
        FROM public.audit_logs
        WHERE reason LIKE 'Removal authorization:%'
    ) AS remaining_test_audits,

    (
        SELECT count(*)
        FROM private.custom_field_value_revisions r
        LEFT JOIN public.projects p
            ON p.id = r.project_id
        WHERE p.id IS NULL
    ) AS orphaned_target_revisions,

    (
        SELECT count(*)
        FROM private.custom_field_definition_revisions r
        LEFT JOIN public.custom_field_definitions d
            ON d.id = r.field_definition_id
        WHERE d.id IS NULL
    ) AS orphaned_definition_revisions,

    (
        SELECT count(*)
        FROM supabase_migrations.schema_migrations
    ) AS migration_count;
