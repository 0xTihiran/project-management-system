SELECT
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE
    (
        n.nspname = 'public'
        AND p.proname IN (
            'prepare_attachment_upload',
            'finalize_attachment_upload',
            'cancel_attachment_upload',
            'list_attachments',
            'get_attachment_details',
            'update_attachment_description',
            'delete_attachment'
        )
    )
    OR
    (
        n.nspname = 'private'
        AND p.proname IN (
            'build_attachment_response',
            'validate_attachment_upload_input'
        )
    )
ORDER BY p.proname;