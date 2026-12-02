
select
    c.relname as table_name,

    has_table_privilege(
        'anon', c.oid, 'SELECT'
    ) as anon_select,

    has_table_privilege(
        'authenticated', c.oid, 'SELECT'
    ) as authenticated_select,

    has_table_privilege(
        'authenticated', c.oid, 'INSERT'
    ) as authenticated_insert,

    has_table_privilege(
        'authenticated', c.oid, 'UPDATE'
    ) as authenticated_update,

    has_table_privilege(
        'authenticated', c.oid, 'DELETE'
    ) as authenticated_delete

from pg_class c
join pg_namespace n
    on n.oid = c.relnamespace

where n.nspname = 'public'
  and c.relkind = 'r'
  and c.relname in (
      'profiles',
      'projects',
      'project_members',
      'activities'
  )

order by c.relname;
