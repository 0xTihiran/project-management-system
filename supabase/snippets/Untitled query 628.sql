
SELECT
    a.pid,
    a.application_name,
    a.state,
    a.wait_event_type,
    a.wait_event,
    pg_blocking_pids(a.pid) AS blocking_pids
FROM pg_stat_activity a
WHERE a.application_name IN (
    'pms_concurrency_A',
    'pms_concurrency_B'
)
ORDER BY a.application_name;
