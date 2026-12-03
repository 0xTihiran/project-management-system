
select
    pid,
    application_name,
    state,
    wait_event_type,
    wait_event,
    pg_blocking_pids(pid) as blocking_pids,
    now() - query_start as query_duration,
    query
from pg_stat_activity
where pid in (5379, 5014)
   or application_name in (
       'pms_concurrency_A',
       'pms_concurrency_B'
   )
order by application_name;
