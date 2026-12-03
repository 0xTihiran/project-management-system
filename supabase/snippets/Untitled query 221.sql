
SELECT

    current_user AS current_database_role,

    (
        SELECT count(*)
        FROM supabase_migrations.schema_migrations
    ) AS migration_count,

    (
        SELECT count(*)

        FROM public.custom_field_values v

        WHERE private.get_custom_field_value_revision(
            v.project_id,
            v.activity_id,
            v.field_definition_id
        ) < 1

    ) AS values_without_revisions,

    (
        SELECT count(*)

        FROM private.custom_field_definition_revisions d

        WHERE d.revision IS DISTINCT FROM (

            SELECT coalesce(sum(r.revision), 0)

            FROM private.custom_field_value_revisions r

            WHERE r.project_id = d.project_id

              AND r.field_definition_id =
                  d.field_definition_id

        )

    ) AS inconsistent_aggregate_revisions,

    (
        SELECT count(*)

        FROM private.custom_field_value_revisions r

        WHERE NOT EXISTS (

            SELECT 1

            FROM private.custom_field_definition_revisions d

            WHERE d.project_id = r.project_id

              AND d.field_definition_id =
                  r.field_definition_id

        )

    ) AS missing_aggregate_records;
