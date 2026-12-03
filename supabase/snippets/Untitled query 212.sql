
SELECT
    to_regclass(
        'private.custom_field_value_revisions'
    ) AS value_revision_table,

    to_regclass(
        'private.custom_field_definition_revisions'
    ) AS definition_revision_table,

    (
        SELECT count(*)
        FROM supabase_migrations.schema_migrations
    ) AS migration_count;
