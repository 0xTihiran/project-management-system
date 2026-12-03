SELECT
    'function' AS object_type,
    n.nspname || '.' || p.proname AS object_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname IN ('public', 'private')
AND p.prokind = 'f'
AND (
    p.proname LIKE '%attachment%'
    OR p.proname LIKE '%storage%'
)

UNION ALL

SELECT
    'constraint',
    c.conname,
    pg_get_constraintdef(c.oid)
FROM pg_constraint c
WHERE c.conrelid =
    'private.attachment_upload_reservations'::regclass

UNION ALL

SELECT
    'policy',
    policyname,
    concat(
        'Command: ', cmd,
        '; Roles: ', roles::text,
        '; USING: ', qual,
        '; WITH CHECK: ', with_check
    )
FROM pg_policies
WHERE schemaname = 'storage'
AND tablename = 'objects'

ORDER BY object_type, object_name;