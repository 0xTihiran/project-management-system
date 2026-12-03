SELECT
    pid,
    application_name,
    pg_terminate_backend(pid) AS terminated
FROM pg_stat_activity
WHERE application_name IN (
    'pms_concurrency_A',
    'pms_concurrency_B'
)
AND datname = current_database()
AND pid <> pg_backend_pid();