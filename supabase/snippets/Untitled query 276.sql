
WITH expected_functions(function_name, signature) AS (
    VALUES
        (
            'get_custom_field_value_revision',
            'private.get_custom_field_value_revision(uuid,uuid,uuid)'
        ),
        (
            'get_custom_field_definition_revision',
            'private.get_custom_field_definition_revision(uuid,uuid)'
        ),
        (
            'record_custom_field_mutation_revision',
            'private.record_custom_field_mutation_revision()'
        ),
        (
            'protect_custom_field_revision_history',
            'private.protect_custom_field_revision_history()'
        ),
        (
            'get_custom_field_value_snapshot',
            'private.get_custom_field_value_snapshot(uuid,uuid,uuid)'
        ),
        (
            'get_custom_field_definition_snapshot',
            'private.get_custom_field_definition_snapshot(uuid,uuid)'
        )
)
SELECT
    function_name,
    CASE
        WHEN to_regprocedure(signature) IS NOT NULL
        THEN 'INSTALLED'
        ELSE 'MISSING'
    END AS installation_status
FROM expected_functions;
