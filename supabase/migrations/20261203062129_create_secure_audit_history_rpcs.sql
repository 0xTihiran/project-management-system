
-- ============================================================
-- Secure Audit History authorization and retrieval
--
-- Active projects: current project authorization.
-- Deleted projects: active original Project Manager only.
-- Audit records remain immutable.
-- ============================================================


-- ============================================================
-- 1. Historical project authorization
-- ============================================================

create function private.can_access_project_audit(
    p_project_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$

    select exists (

        select 1

        from public.projects p

        join public.profiles actor

            on actor.id = auth.uid()

           and actor.is_active

        where p.id = p_project_id

          and (

              (

                  not p.is_deleted

                  and private.can_access_project(p.id)

              )

              or

              (

                  p.is_deleted

                  and actor.role = 'project_manager'

                  and p.project_manager_id = actor.id

              )

          )

    );

$function$;


-- ============================================================
-- 2. Standard audit response formatter
--
-- Summary mode excludes potentially large record snapshots.
-- Detail mode includes original and updated values.
-- ============================================================

create function private.build_audit_entry_response(

    p_entry public.audit_logs,

    p_include_details boolean default false

)
returns jsonb
language plpgsql
stable
set search_path = ''
as $function$
declare

    v_result jsonb;

    v_changes jsonb;

begin

    v_result := jsonb_build_object(

        'audit_id', p_entry.id,

        'project_id', p_entry.project_id,

        'project_name', p_entry.project_name,

        'entity_type', p_entry.entity_type,

        'entity_id', p_entry.entity_id,

        'entity_name', p_entry.entity_name,

        'hierarchy_path', p_entry.hierarchy_path,

        'action_type', p_entry.action_type,

        'changed_fields',

            coalesce(
                to_jsonb(p_entry.changed_fields),
                '[]'::jsonb
            ),

        'reason', p_entry.reason,

        'performed_by', p_entry.performed_by,

        'performed_by_name',
            p_entry.performed_by_name,

        'performed_by_role',
            p_entry.performed_by_role,

        'performed_at', p_entry.performed_at,

        'transaction_id', p_entry.transaction_id,

        'is_immutable', true

    );


    if coalesce(p_include_details, false) then

        select coalesce(

            jsonb_agg(

                jsonb_build_object(

                    'field', f.field_name,

                    'before',

                        p_entry.before_data
                            -> f.field_name,

                    'after',

                        p_entry.after_data
                            -> f.field_name,

                    'before_exists',

                        coalesce(
                            p_entry.before_data
                                ? f.field_name,
                            false
                        ),

                    'after_exists',

                        coalesce(
                            p_entry.after_data
                                ? f.field_name,
                            false
                        )

                )

                order by f.field_order

            ),

            '[]'::jsonb

        )

        into v_changes

        from unnest(

            coalesce(
                p_entry.changed_fields,
                array[]::text[]
            )

        ) with ordinality

            as f(field_name, field_order);


        v_result := v_result || jsonb_build_object(

            'before_data', p_entry.before_data,

            'after_data', p_entry.after_data,

            'original_planned_dates',
                p_entry.original_planned_dates,

            'field_changes', v_changes

        );

    end if;


    return v_result;

end;
$function$;


-- ============================================================
-- 3. Centralized and project-specific Audit History
-- ============================================================

create function public.list_audit_history(

    p_project_id uuid default null,

    p_entity_type text default null,

    p_entity_id uuid default null,

    p_action_type text default null,

    p_performed_by uuid default null,

    p_from timestamptz default null,

    p_to timestamptz default null,

    p_search text default null,

    p_include_deleted_projects boolean default true,

    p_limit integer default 24,

    p_offset integer default 0

)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_search text;

    v_result jsonb;

begin

    perform private.require_active_user();


    -- Explicit project requests must be authorized.

    if p_project_id is not null

       and not private.can_access_project_audit(
           p_project_id
       )

    then

        raise exception
            using
                errcode = '42501',
                message = 'Audit History access denied';

    end if;


    -- Validate pagination.

    if p_limit is null

       or p_limit not between 1 and 100

       or p_offset is null

       or p_offset < 0

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid audit pagination';

    end if;


    if p_include_deleted_projects is null then

        raise exception
            using
                errcode = '22023',
                message = 'Deleted project filter is required';

    end if;


    -- Date range uses inclusive start and exclusive end.

    if p_from is not null

       and p_to is not null

       and p_from >= p_to

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid audit date range';

    end if;


    v_search := nullif(btrim(p_search), '');


    if length(v_search) > 250

       or length(p_entity_type) > 100

       or length(p_action_type) > 100

    then

        raise exception
            using
                errcode = '22023',
                message = 'Audit filter exceeds maximum length';

    end if;


    with authorized_projects as materialized (

        select

            p.id,

            p.is_deleted

        from public.projects p

        where (

            p_project_id is null

            or p.id = p_project_id

        )

        and (

            p_include_deleted_projects

            or not p.is_deleted

        )

        and private.can_access_project_audit(p.id)

    ),

    filtered_entries as materialized (

        select

            a.id,

            a.performed_at,

            p.is_deleted as project_is_deleted

        from public.audit_logs a

        join authorized_projects p

            on p.id = a.project_id

        where (

            p_entity_type is null

            or a.entity_type::text = p_entity_type

        )

        and (

            p_entity_id is null

            or a.entity_id = p_entity_id

        )

        and (

            p_action_type is null

            or a.action_type::text = p_action_type

        )

        and (

            p_performed_by is null

            or a.performed_by = p_performed_by

        )

        and (

            p_from is null

            or a.performed_at >= p_from

        )

        and (

            p_to is null

            or a.performed_at < p_to

        )

        and (

            v_search is null

            or strpos(

                lower(coalesce(a.project_name, '')),

                lower(v_search)

            ) > 0

            or strpos(

                lower(coalesce(a.entity_name, '')),

                lower(v_search)

            ) > 0

            or strpos(

                lower(coalesce(a.hierarchy_path, '')),

                lower(v_search)

            ) > 0

            or strpos(

                lower(coalesce(a.performed_by_name, '')),

                lower(v_search)

            ) > 0

            or strpos(

                lower(coalesce(a.reason, '')),

                lower(v_search)

            ) > 0

            or strpos(

                lower(a.action_type::text),

                lower(v_search)

            ) > 0

        )

    ),

    paginated_entries as materialized (

        select f.*

        from filtered_entries f

        order by

            f.performed_at desc,

            f.id desc

        limit p_limit

        offset p_offset

    )

    select jsonb_build_object(

        'entries',

        coalesce(

            (

                select jsonb_agg(

                    private.build_audit_entry_response(
                        a,
                        false
                    )

                    || jsonb_build_object(

                        'project_is_deleted',

                        f.project_is_deleted

                    )

                    order by

                        f.performed_at desc,

                        f.id desc

                )

                from paginated_entries f

                join public.audit_logs a

                    on a.id = f.id

            ),

            '[]'::jsonb

        ),

        'project_id', p_project_id,

        'total_count',

            (select count(*) from filtered_entries),

        'returned_count',

            (select count(*) from paginated_entries),

        'limit', p_limit,

        'offset', p_offset,

        'has_more',

            (

                select count(*)

                from filtered_entries

            ) > p_offset::bigint + p_limit,

        'includes_deleted_projects',

            p_include_deleted_projects,

        'sort_order', 'newest_first'

    )

    into v_result;


    return v_result;

end;
$function$;


-- ============================================================
-- 4. Complete individual audit entry
-- ============================================================

create function public.get_audit_entry(
    p_audit_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_entry public.audit_logs;

    v_project_is_deleted boolean;

begin

    perform private.require_active_user();


    select a.*

    into v_entry

    from public.audit_logs a

    where a.id = p_audit_id

      and private.can_access_project_audit(
          a.project_id
      );


    -- Missing and unauthorized records produce
    -- the same response.

    if not found then

        raise exception
            using
                errcode = '42501',
                message = 'Audit entry unavailable';

    end if;


    select p.is_deleted

    into strict v_project_is_deleted

    from public.projects p

    where p.id = v_entry.project_id;


    return private.build_audit_entry_response(

        v_entry,

        true

    )

    || jsonb_build_object(

        'project_is_deleted',

        v_project_is_deleted

    );

end;
$function$;


-- ============================================================
-- 5. Authorized historical project discovery
--
-- p_visibility:
--   all     = active and authorized deleted projects
--   active  = non-deleted projects
--   deleted = authorized deleted projects only
-- ============================================================

create function public.list_audit_projects(

    p_search text default null,

    p_visibility text default 'all',

    p_limit integer default 24,

    p_offset integer default 0

)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_search text;

    v_result jsonb;

begin

    perform private.require_active_user();


    if p_visibility is null

       or p_visibility not in (

           'all',

           'active',

           'deleted'

       )

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid historical project filter';

    end if;


    if p_limit is null

       or p_limit not between 1 and 100

       or p_offset is null

       or p_offset < 0

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid pagination parameters';

    end if;


    v_search := nullif(btrim(p_search), '');


    if length(v_search) > 250 then

        raise exception
            using
                errcode = '22023',
                message = 'Search exceeds maximum length';

    end if;


    with authorized_projects as materialized (

        select p.*

        from public.projects p

        where private.can_access_project_audit(p.id)

          and (

              p_visibility = 'all'

              or (

                  p_visibility = 'active'

                  and not p.is_deleted

              )

              or (

                  p_visibility = 'deleted'

                  and p.is_deleted

              )

          )

          and (

              v_search is null

              or strpos(

                  lower(p.name),

                  lower(v_search)

              ) > 0

              or strpos(

                  lower(p.project_code),

                  lower(v_search)

              ) > 0

          )

    ),

    project_history as materialized (

        select

            p.*,

            history.audit_count,

            history.latest_audit_at

        from authorized_projects p

        cross join lateral (

            select

                count(*) as audit_count,

                max(a.performed_at)
                    as latest_audit_at

            from public.audit_logs a

            where a.project_id = p.id

        ) history

    ),

    paginated_projects as materialized (

        select p.*

        from project_history p

        order by

            p.latest_audit_at desc nulls last,

            p.id desc

        limit p_limit

        offset p_offset

    )

    select jsonb_build_object(

        'projects',

        coalesce(

            (

                select jsonb_agg(

                    jsonb_build_object(

                        'project_id', p.id,

                        'project_code', p.project_code,

                        'project_name', p.name,

                        'status', p.status,

                        'is_deleted', p.is_deleted,

                        'deleted_at', p.deleted_at,

                        'project_manager_id',
                            p.project_manager_id,

                        'project_manager_name',
                            manager.full_name,

                        'audit_count', p.audit_count,

                        'latest_audit_at',
                            p.latest_audit_at

                    )

                    order by

                        p.latest_audit_at desc nulls last,

                        p.id desc

                )

                from paginated_projects p

                join public.profiles manager

                    on manager.id = p.project_manager_id

            ),

            '[]'::jsonb

        ),

        'visibility', p_visibility,

        'total_count',

            (select count(*) from project_history),

        'returned_count',

            (select count(*) from paginated_projects),

        'limit', p_limit,

        'offset', p_offset,

        'has_more',

            (

                select count(*)

                from project_history

            ) > p_offset::bigint + p_limit

    )

    into v_result;


    return v_result;

end;
$function$;


-- ============================================================
-- 6. Historical project details
--
-- This RPC does not restore ordinary project access.
-- It exposes read-only historical information.
-- ============================================================

create function public.get_audit_project_details(
    p_project_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_project public.projects;

    v_manager_name text;

    v_deleted_by_name text;

    v_statistics jsonb;

    v_report_count bigint;

begin

    perform private.require_active_user();


    if not private.can_access_project_audit(
        p_project_id
    ) then

        raise exception
            using
                errcode = '42501',
                message = 'Historical project unavailable';

    end if;


    select p.*

    into strict v_project

    from public.projects p

    where p.id = p_project_id;


    select p.full_name

    into v_manager_name

    from public.profiles p

    where p.id = v_project.project_manager_id;


    select p.full_name

    into v_deleted_by_name

    from public.profiles p

    where p.id = v_project.deleted_by;


    select jsonb_build_object(

        'total_entries', count(*),

        'first_audit_at', min(a.performed_at),

        'latest_audit_at', max(a.performed_at),

        'project_deletion_count',

            count(*) filter (

                where a.action_type::text =
                    'project_deleted'

            ),

        'activity_deletion_count',

            count(*) filter (

                where a.action_type::text =
                    'activity_deleted'

            ),

        'report_generation_count',

            count(*) filter (

                where a.action_type::text =
                    'report_generated'

            )

    )

    into v_statistics

    from public.audit_logs a

    where a.project_id = p_project_id;


    select count(*)

    into v_report_count

    from public.project_reports r

    where r.project_id = p_project_id;


    return jsonb_build_object(

        'project_id', v_project.id,

        'project_code', v_project.project_code,

        'project_name', v_project.name,

        'description', v_project.description,

        'department', v_project.department,

        'category', v_project.category,

        'status', v_project.status,

        'priority', v_project.priority,

        'project_manager_id',
            v_project.project_manager_id,

        'project_manager_name',
            v_manager_name,

        'planned_start_date',
            v_project.planned_start_date,

        'planned_completion_date',
            v_project.planned_completion_date,

        'actual_start_date',
            v_project.actual_start_date,

        'actual_completion_date',
            v_project.actual_completion_date,

        'is_deleted', v_project.is_deleted,

        'deleted_at', v_project.deleted_at,

        'deleted_by', v_project.deleted_by,

        'deleted_by_name', v_deleted_by_name,

        'deletion_reason', v_project.deletion_reason,

        'created_at', v_project.created_at,

        'updated_at', v_project.updated_at,

        'audit_statistics', v_statistics,

        'preserved_report_count', v_report_count,

        'can_access_live_project',

            private.can_access_project(p_project_id),

        'is_read_only', true,

        'can_restore', false

    );

end;
$function$;


-- ============================================================
-- 7. Extend existing report generation audit retrieval
--
-- Historical authorization is used here instead of
-- ordinary live project authorization.
--
-- The immutable report itself remains protected by
-- the existing report retrieval rules.
-- ============================================================

create or replace function public.get_project_report_audit(
    p_report_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_report public.project_reports;

    v_audit public.audit_logs;

    v_has_audit boolean;

    v_integrity_valid boolean := false;

    v_audit_data jsonb;

begin

    perform private.require_active_user();


    select r.*

    into v_report

    from public.project_reports r

    where r.id = p_report_id

      and private.can_access_project_audit(
          r.project_id
      );


    if not found then

        raise exception
            using
                errcode = '42501',
                message = 'Report audit unavailable';

    end if;


    select a.*

    into v_audit

    from public.audit_logs a

    where a.project_id = v_report.project_id

      and a.entity_id = v_report.id

      and a.entity_type::text = 'report'

      and a.action_type::text = 'report_generated';


    v_has_audit := found;


    if v_has_audit then

        v_integrity_valid := coalesce(

            v_audit.performed_by =
                v_report.generated_by

            and v_audit.performed_by_role =
                v_report.generated_by_role

            and v_audit.entity_name =
                v_report.report_reference

            and (

                v_audit.after_data
                    ->> 'content_hash'

            ) = v_report.content_hash,

            false

        );


        v_audit_data :=
            private.build_audit_entry_response(
                v_audit,
                true
            );

    end if;


    return jsonb_build_object(

        'report_id', v_report.id,

        'project_id', v_report.project_id,

        'report_reference',
            v_report.report_reference,

        'has_generation_audit', v_has_audit,

        'audit_integrity_valid', v_integrity_valid,

        'audit', v_audit_data

    );

end;
$function$;


-- ============================================================
-- 8. Audit retrieval indexes
-- ============================================================

create index audit_logs_history_time_idx

    on public.audit_logs (

        performed_at desc,

        id desc

    );


create index audit_logs_history_entity_idx

    on public.audit_logs (

        project_id,

        entity_type,

        entity_id,

        performed_at desc,

        id desc

    );


create index audit_logs_history_action_idx

    on public.audit_logs (

        project_id,

        action_type,

        performed_at desc,

        id desc

    );


create index audit_logs_history_actor_idx

    on public.audit_logs (

        project_id,

        performed_by,

        performed_at desc,

        id desc

    );


-- ============================================================
-- 9. Protect internal functions
-- ============================================================

revoke all on function

    private.can_access_project_audit(uuid),

    private.build_audit_entry_response(
        public.audit_logs,
        boolean
    )

from public, anon, authenticated;


-- ============================================================
-- 10. Explicit Audit History execution allowlist
-- ============================================================

do $permissions$
declare

    v_signature text;

    v_function regprocedure;

begin

    foreach v_signature in array array[

        'public.list_audit_history(uuid,text,uuid,text,uuid,timestamptz,timestamptz,text,boolean,integer,integer)',

        'public.get_audit_entry(uuid)',

        'public.list_audit_projects(text,text,integer,integer)',

        'public.get_audit_project_details(uuid)',

        'public.get_project_report_audit(uuid)'

    ]

    loop

        v_function := to_regprocedure(v_signature);


        if v_function is null then

            raise exception

                'Required Audit History RPC missing: %',

                v_signature;

        end if;


        if not exists (

            select 1

            from pg_proc p

            where p.oid = v_function

              and p.prosecdef

              and p.provolatile = 's'

              and exists (

                  select 1

                  from unnest(

                      coalesce(
                          p.proconfig,
                          array[]::text[]
                      )

                  ) as config(setting)

                  where config.setting in (

                      'search_path=""',

                      'search_path='

                  )

              )

        ) then

            raise exception

                'Invalid Audit History RPC configuration: %',

                v_signature;

        end if;


        execute format(

            'REVOKE ALL ON FUNCTION %s
             FROM PUBLIC, anon, authenticated',

            v_function

        );


        execute format(

            'GRANT EXECUTE ON FUNCTION %s
             TO authenticated',

            v_function

        );

    end loop;

end;
$permissions$;


-- ============================================================
-- 11. Preserve direct table restrictions
-- ============================================================

revoke all privileges on table

    public.audit_logs,

    public.project_reports

from public, anon, authenticated;


-- ============================================================
-- 12. Document historical authorization contracts
-- ============================================================

comment on function private.can_access_project_audit(uuid)

is 'Historical authorization: current access for non-deleted projects; active original Project Manager only for deleted projects.';


comment on function public.get_audit_entry(uuid)

is 'Returns an immutable authorized audit record, including before and after values and original planned dates.';


comment on function public.get_audit_project_details(uuid)

is 'Read-only historical project information without restoring ordinary project access.';


comment on function public.get_project_report_audit(uuid)

is 'Authorized report generation audit retrieval, including owner-only access after project deletion.';


-- ============================================================
-- 13. Final authorization verification
-- ============================================================

do $security$
declare

    v_rpc_count integer;

begin

    select count(*)

    into v_rpc_count

    from pg_proc p

    join pg_namespace n

        on n.oid = p.pronamespace

    where n.nspname = 'public'

      and p.prokind = 'f'

      and p.prosecdef

      and not exists (

          select 1

          from pg_depend d

          where d.classid = 'pg_proc'::regclass

            and d.objid = p.oid

            and d.refclassid = 'pg_extension'::regclass

            and d.deptype = 'e'

      )

      and has_function_privilege(

          'authenticated',

          p.oid,

          'EXECUTE'

      );


    if v_rpc_count <> 54 then

        raise exception

            'Expected 54 authenticated public RPCs, found %',

            v_rpc_count;

    end if;


    if has_table_privilege(

        'authenticated',

        'public.audit_logs',

        'SELECT, INSERT, UPDATE, DELETE, TRUNCATE'

    )

    or has_any_column_privilege(

        'authenticated',

        'public.audit_logs',

        'SELECT, INSERT, UPDATE, REFERENCES'

    )

    or has_function_privilege(

        'authenticated',

        'private.can_access_project_audit(uuid)',

        'EXECUTE'

    )

    or has_schema_privilege(

        'authenticated',

        'private',

        'USAGE'

    )

    then

        raise exception

            'Unexpected direct Audit History privilege';

    end if;


    if exists (

        select 1

        from pg_proc p

        join pg_namespace n

            on n.oid = p.pronamespace

        where n.nspname = 'public'

          and p.proname in (

              'list_audit_history',

              'get_audit_entry',

              'list_audit_projects',

              'get_audit_project_details',

              'get_project_report_audit'

          )

          and has_function_privilege(

              'anon',

              p.oid,

              'EXECUTE'

          )

    ) then

        raise exception

            'Unexpected anonymous Audit History access';

    end if;


    raise notice

        'Secure Audit History authorization configured';

    raise notice

        'Total authenticated public RPCs: %',

        v_rpc_count;

end;
$security$;
