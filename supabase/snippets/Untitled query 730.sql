
SELECT
    to_regclass(
        'private.custom_field_value_revisions'
    ) IS NOT NULL AS value_revision_table_exists,

    to_regclass(
        'private.custom_field_definition_revisions'
    ) IS NOT NULL AS definition_revision_table_exists,

    (
        SELECT count(*)
        FROM supabase_migrations.schema_migrations
    ) AS migration_count;
