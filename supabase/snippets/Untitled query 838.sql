SELECT
    n.nspname AS schema_name,
    p.proname AS function_name,
    pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE p.prokind = 'f'
AND (
    (
        n.nspname = 'private'
        AND (
            p.proname LIKE '%variance%'
            OR p.proname LIKE '%report%'
        )
    )
    OR
    (
        n.nspname = 'public'
        AND p.proname IN (
            'get_project_report_eligibility',
            'preview_completed_project_report',
            'generate_completed_project_report',
            'get_project_report',
            'list_project_reports',
            'verify_project_report',
            'get_project_report_audit'
        )
    )
)
ORDER BY n.nspname, p.proname;