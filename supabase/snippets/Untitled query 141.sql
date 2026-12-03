
select
    a.pid,
    a.application_name,
    a.state,
    l.locktype,
    l.mode,
    l.granted
from pg_stat_activity a
left join pg_locks l
    on l.pid = a.pid
    and l.locktype = 'advisory'
where a.application_name in (
    'pms_concurrency_A',
    'pms_concurrency_B'
)
order by a.application_name;
