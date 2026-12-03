
SELECT
    pg_get_functiondef(
        'private.build_custom_field_value_response(uuid,uuid,uuid,boolean)'
        ::regprocedure
    ) AS retrieval_function,

    pg_get_functiondef(
        'private.get_custom_field_value_snapshot(uuid,uuid,uuid)'
        ::regprocedure
    ) AS snapshot_function;
