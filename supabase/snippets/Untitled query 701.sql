
SELECT
    pid,
    application_name,
    state,
    xact_start,
    wait_event_type,
    wait_event,
    pg_blocking_pids(pid) AS blocking_pids
FROM pg_stat_activity
WHERE application_name IN (
    'pms_concurrency_A',
    'pms_concurrency_B'
)
ORDER BY application_name;
