
-- ============================================================
-- Secure application read RPCs
-- Authorized project listing and detailed record retrieval.
-- ============================================================


-- 1. Shared project read authorization helper.

create function private.require_project_read_access(
    p_project_id uuid
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin

    perform private.require_active_user();

    if not coalesce(
        private.can_access_project(p_project_id),
        false
    ) then

        raise exception
            using
                errcode = '42501',
                message = 'Project access denied';

    end if;

end;
$function$;


-- ============================================================
-- 2. Authorized project listing
-- ============================================================

create function public.list_projects(

    p_search text default null,

    p_status public.project_status default null,

    p_priority public.priority_level default null,

    p_schedule_health public.schedule_health default null,

    p_sort_by text default 'updated_at',

    p_sort_direction text default 'desc',

    p_limit integer default 12,

    p_offset integer default 0

)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;

    v_search text;

    v_result jsonb;

begin

    v_user_id := private.require_active_user();

    v_search := nullif(btrim(p_search), '');


    -- Validate pagination and sorting.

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


    if p_sort_by is null

       or p_sort_by not in (

           'name',
           'project_code',
           'created_at',
           'updated_at',
           'planned_completion_date'

       )

       or p_sort_direction is null

       or p_sort_direction not in ('asc', 'desc')

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid project sorting parameters';

    end if;


    if length(v_search) > 250 then

        raise exception
            using
                errcode = '22023',
                message = 'Search exceeds 250 characters';

    end if;


    with authorized_projects as materialized (

        select

            p.*,

            private.get_project_schedule_health(
                p.id
            ) as schedule_health

        from public.projects p

        where not p.is_deleted

          and private.can_access_project(p.id)

          and (

              p_status is null

              or p.status = p_status

          )

          and (

              p_priority is null

              or p.priority = p_priority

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

              or strpos(
                  lower(coalesce(p.description, '')),
                  lower(v_search)
              ) > 0

              or strpos(
                  lower(coalesce(p.department, '')),
                  lower(v_search)
              ) > 0

          )

    ),

    filtered_projects as materialized (

        select p.*

        from authorized_projects p

        where p_schedule_health is null

           or p.schedule_health::text =
              p_schedule_health::text

    ),

    ordered_projects as (

        select

            p.*,

            row_number() over (

                order by

                    case when
                        p_sort_by = 'name'
                        and p_sort_direction = 'asc'
                    then lower(p.name) end asc,

                    case when
                        p_sort_by = 'name'
                        and p_sort_direction = 'desc'
                    then lower(p.name) end desc,

                    case when
                        p_sort_by = 'project_code'
                        and p_sort_direction = 'asc'
                    then lower(p.project_code) end asc,

                    case when
                        p_sort_by = 'project_code'
                        and p_sort_direction = 'desc'
                    then lower(p.project_code) end desc,

                    case when
                        p_sort_by = 'created_at'
                        and p_sort_direction = 'asc'
                    then p.created_at end asc,

                    case when
                        p_sort_by = 'created_at'
                        and p_sort_direction = 'desc'
                    then p.created_at end desc,

                    case when
                        p_sort_by = 'updated_at'
                        and p_sort_direction = 'asc'
                    then p.updated_at end asc,

                    case when
                        p_sort_by = 'updated_at'
                        and p_sort_direction = 'desc'
                    then p.updated_at end desc,

                    case when
                        p_sort_by = 'planned_completion_date'
                        and p_sort_direction = 'asc'
                    then p.planned_completion_date end asc,

                    case when
                        p_sort_by = 'planned_completion_date'
                        and p_sort_direction = 'desc'
                    then p.planned_completion_date end desc,

                    p.id asc

            ) as result_order

        from filtered_projects p

    ),

    paginated_projects as materialized (

        select p.*

        from ordered_projects p

        order by p.result_order

        limit p_limit

        offset p_offset

    )

    select jsonb_build_object(

        'projects',

        coalesce(

            (

                select jsonb_agg(

                    jsonb_build_object(

                        'id', p.id,

                        'project_code', p.project_code,

                        'name', p.name,

                        'description', p.description,

                        'department', p.department,

                        'category', p.category,

                        'priority', p.priority,

                        'status', p.status,

                        'project_manager_id',
                            p.project_manager_id,

                        'project_manager_name',
                            manager.full_name,

                        'planned_start_date',
                            p.planned_start_date,

                        'planned_completion_date',
                            p.planned_completion_date,

                        'actual_start_date',
                            p.actual_start_date,

                        'actual_completion_date',
                            p.actual_completion_date,

                        'overall_progress',
                            private.calculate_project_progress(
                                p.id
                            ),

                        'schedule_health',
                            p.schedule_health,

                        'days_remaining',
                            private.calculate_days_remaining(
                                p.planned_completion_date
                            ),

                        'can_manage_project',
                            private.can_manage_project(p.id),

                        'created_at', p.created_at,

                        'updated_at', p.updated_at

                    )

                    order by p.result_order

                )

                from paginated_projects p

                join public.profiles manager

                    on manager.id = p.project_manager_id

            ),

            '[]'::jsonb

        ),

        'total_count',

            (select count(*) from filtered_projects),

        'limit', p_limit,

        'offset', p_offset,

        'has_more',

            (

                select count(*)

                from filtered_projects

            ) > p_offset::bigint + p_limit,

        'sort_by', p_sort_by,

        'sort_direction', p_sort_direction

    )

    into v_result;


    return v_result;

end;
$function$;


-- ============================================================
-- 3. Detailed project retrieval
-- ============================================================

create function public.get_project_details(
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

    v_manager jsonb;

    v_can_manage boolean;

begin

    perform private.require_project_read_access(
        p_project_id
    );


    select p.*

    into strict v_project

    from public.projects p

    where p.id = p_project_id

      and not p.is_deleted;


    select jsonb_build_object(

        'id', p.id,

        'full_name', p.full_name,

        'department', p.department,

        'designation', p.designation,

        'is_active', p.is_active

    )

    into v_manager

    from public.profiles p

    where p.id = v_project.project_manager_id;


    v_can_manage :=
        private.can_manage_project(p_project_id);


    return jsonb_build_object(

        'project', to_jsonb(v_project),

        'project_manager', v_manager,

        'overall_progress',
            private.calculate_project_progress(
                p_project_id
            ),

        'schedule_health',
            private.get_project_schedule_health(
                p_project_id
            ),

        'days_remaining',
            private.calculate_days_remaining(
                v_project.planned_completion_date
            ),

        'planned_dates_locked', true,

        'can_manage_project', v_can_manage,

        'is_project_read_only', not v_can_manage,

        'is_completed',
            v_project.status = 'completed',

        'activity_count',

            (

                select count(*)

                from public.activities a

                where a.project_id = p_project_id

                  and not a.is_deleted

            ),

        'main_stage_count',

            (

                select count(*)

                from public.activities a

                where a.project_id = p_project_id

                  and a.parent_id is null

                  and not a.is_deleted

            ),

        'report_eligible',

            v_project.status = 'completed'

            and exists (

                select 1

                from public.project_closure_details c

                where c.project_id = p_project_id

            )

    );

end;
$function$;


-- ============================================================
-- 4. Ordered activity hierarchy
--
-- Reuse the existing dashboard hierarchy calculation.
-- Return an ordered flat hierarchy with parent references.
-- The frontend can construct arbitrary nesting levels.
-- ============================================================

create function public.get_project_activities(
    p_project_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_activities jsonb;

begin

    perform private.require_project_read_access(
        p_project_id
    );


    select coalesce(

        jsonb_agg(

            to_jsonb(h)

            || jsonb_build_object(

                'name', a.name,

                'description', a.description,

                'department', a.department,

                'owner_id', a.owner_id,

                'owner_name', owner.full_name,

                'remarks', a.remarks,

                'planned_date_locked', true,

                'created_at', a.created_at

            )

            order by h.sort_path, h.activity_id

        ),

        '[]'::jsonb

    )

    into v_activities

    from private.get_project_dashboard_activities(
        p_project_id
    ) h

    join public.activities a

        on a.id = h.activity_id

       and a.project_id = p_project_id

       and not a.is_deleted

    left join public.profiles owner

        on owner.id = a.owner_id;


    return jsonb_build_object(

        'project_id', p_project_id,

        'activities', v_activities,

        'total_count',
            jsonb_array_length(v_activities),

        'can_manage_project',
            private.can_manage_project(p_project_id),

        'hierarchy_format',
            'ordered_flat_hierarchy'

    );

end;
$function$;


-- ============================================================
-- 5. Individual activity details
-- ============================================================

create function public.get_activity_details(

    p_project_id uuid,

    p_activity_id uuid

)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_activity public.activities;

    v_owner jsonb;

    v_child_count bigint;

begin

    perform private.require_project_read_access(
        p_project_id
    );


    select a.*

    into v_activity

    from public.activities a

    where a.id = p_activity_id

      and a.project_id = p_project_id

      and not a.is_deleted;


    -- Use the same response for missing, deleted and
    -- cross-project activity identifiers.

    if not found then

        raise exception
            using
                errcode = '42501',
                message = 'Activity unavailable';

    end if;


    select jsonb_build_object(

        'id', p.id,

        'full_name', p.full_name,

        'department', p.department,

        'designation', p.designation,

        'is_active', p.is_active

    )

    into v_owner

    from public.profiles p

    where p.id = v_activity.owner_id;


    select count(*)

    into v_child_count

    from public.activities a

    where a.project_id = p_project_id

      and a.parent_id = p_activity_id

      and not a.is_deleted;


    return jsonb_build_object(

        'activity', to_jsonb(v_activity),

        'owner', v_owner,

        'hierarchy_path',
            private.get_activity_hierarchy_path(
                p_activity_id
            ),

        'effective_progress',
            private.calculate_activity_progress(
                p_project_id,
                p_activity_id
            ),

        'schedule_health',
            private.get_activity_schedule_health(
                p_project_id,
                p_activity_id
            ),

        'days_remaining',
            private.calculate_days_remaining(
                v_activity.planned_completion_date
            ),

        'child_count', v_child_count,

        'is_leaf', v_child_count = 0,

        'is_main_stage',
            v_activity.parent_id is null,

        'planned_date_locked', true,

        'can_manage_project',
            private.can_manage_project(p_project_id)

    );

end;
$function$;


-- ============================================================
-- 6. Protect the internal authorization helper
-- ============================================================

revoke all on function
    private.require_project_read_access(uuid)
from public, anon, authenticated;


-- ============================================================
-- 7. Explicit authenticated read RPC allowlist
--
-- Resolve exact signatures rather than granting all
-- overloads or all functions in the public schema.
--
-- Missing signatures cause the migration to fail safely.
-- ============================================================

do $permissions$
declare

    v_signature text;

    v_function regprocedure;

begin

    foreach v_signature in array array[

        -- New application read functions.

        'public.list_projects(text,public.project_status,public.priority_level,public.schedule_health,text,text,integer,integer)',

        'public.get_project_details(uuid)',

        'public.get_project_activities(uuid)',

        'public.get_activity_details(uuid,uuid)',


        -- Existing progress and dashboard functions.

        'public.get_project_progress(uuid)',

        'public.get_activity_progress(uuid,uuid)',

        'public.get_portfolio_dashboard()',

        'public.get_project_dashboard(uuid)',


        -- Existing team and custom field functions.

        'public.get_project_team(uuid)',

        'public.get_assignable_project_users(uuid,text,integer,integer)',

        'public.get_custom_field_definitions(uuid,boolean)',

        'public.get_custom_field_values(uuid,uuid)',

        'public.get_custom_field_definition_details(uuid,uuid)',


        -- Existing reminder and notification functions.

        'public.get_project_reminder_settings(uuid)',

        'public.get_deadline_notifications(integer)',


        -- Existing completion and closure functions.

        'public.get_project_completion_eligibility(uuid)',

        'public.get_project_closure_details(uuid)',


        -- Existing report retrieval functions.

        'public.get_project_report_eligibility(uuid)',

        'public.preview_completed_project_report(uuid)',

        'public.get_project_report(uuid)',

        'public.list_project_reports(uuid,integer,integer)',

        'public.verify_project_report(uuid)'

    ]

    loop

        v_function := to_regprocedure(v_signature);


        if v_function is null then

            raise exception
                'Required read RPC signature missing: %',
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
-- 8. Document application read contracts
-- ============================================================

comment on function public.list_projects(
    text,
    public.project_status,
    public.priority_level,
    public.schedule_health,
    text,
    text,
    integer,
    integer
) is

    'Authorized project listing with literal text search, validated filters, deterministic sorting and bounded pagination.';


comment on function public.get_project_details(uuid) is

    'Detailed project retrieval requiring an active profile and current project authorization.';


comment on function public.get_project_activities(uuid) is

    'Ordered flat activity hierarchy with parent references, effective progress and immutable planned dates.';


comment on function public.get_activity_details(uuid, uuid) is

    'Authorized individual activity retrieval. Deleted and cross-project activity identifiers are rejected.';
