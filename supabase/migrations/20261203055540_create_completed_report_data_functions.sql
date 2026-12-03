
-- ============================================================
-- Completed project report data aggregation
-- Internal report dataset for preview, export and snapshots.
-- ============================================================


-- 1. Project information.

create function private.get_report_project_information(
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
begin

    v_project :=
        private.require_active_project(p_project_id);

    return jsonb_build_object(

        'project_id', v_project.id,
        'project_code', v_project.project_code,
        'name', v_project.name,
        'description', v_project.description,
        'objectives', v_project.objectives,
        'scope', v_project.scope,
        'department', v_project.department,
        'category', v_project.category,
        'priority', v_project.priority,
        'status', v_project.status,
        'project_manager_id',
            v_project.project_manager_id,

        'planned_start_date',
            private.get_report_planned_baseline(
                p_project_id,
                null::uuid,
                'planned_start'
            ),

        'planned_completion_date',
            private.get_report_planned_baseline(
                p_project_id,
                null::uuid,
                'planned_completion'
            ),

        'actual_start_date',
            v_project.actual_start_date,

        'actual_completion_date',
            v_project.actual_completion_date,

        'overall_progress',
            private.calculate_project_progress(
                p_project_id
            ),

        'remarks', v_project.remarks,
        'created_at', v_project.created_at,
        'updated_at', v_project.updated_at

    );

end;
$function$;


-- 2. Project team information.

create function private.get_report_team_members(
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
    v_members jsonb;
begin

    v_project :=
        private.require_active_project(p_project_id);

    select jsonb_build_object(

        'user_id', p.id,
        'full_name', p.full_name,
        'role', p.role,
        'department', p.department,
        'designation', p.designation,
        'is_active', p.is_active,
        'is_primary_manager', true

    )
    into v_manager
    from public.profiles p
    where p.id = v_project.project_manager_id;

    if not found then

        raise exception
            using
                errcode = '23514',
                message = 'Project Manager profile is missing';

    end if;


    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'membership_id', m.id,
                'user_id', p.id,
                'full_name', p.full_name,
                'role', p.role,
                'department', p.department,
                'designation', p.designation,
                'is_active', p.is_active,
                'is_primary_manager', false,
                'assigned_at', m.assigned_at

            )

            order by p.full_name, p.id

        ),

        '[]'::jsonb

    )
    into v_members

    from public.project_members m

    join public.profiles p
        on p.id = m.user_id

    where m.project_id = p_project_id

      and m.is_active = true

      and m.user_id <> v_project.project_manager_id;


    return jsonb_build_object(

        'project_manager', v_manager,

        'members', v_members,

        'assigned_member_count',
            jsonb_array_length(v_members),

        'total_team_count',
            jsonb_array_length(v_members) + 1

    );

end;
$function$;


-- 3. Closure information.

create function private.get_report_closure_details(
    p_project_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
    v_result jsonb;
begin

    select jsonb_build_object(

        'executive_summary', c.executive_summary,
        'achievements', c.achievements,
        'challenges', c.challenges,
        'lessons_learned', c.lessons_learned,
        'recommendations', c.recommendations,
        'final_remarks', c.final_remarks,
        'closed_by', c.closed_by,
        'closed_by_name', p.full_name,
        'closed_at', c.closed_at,
        'updated_by', c.updated_by,
        'updated_at', c.updated_at

    )
    into v_result

    from public.project_closure_details c

    left join public.profiles p
        on p.id = c.closed_by

    where c.project_id = p_project_id;

    if not found then

        raise exception
            using
                errcode = '23514',
                message = 'Project closure details are missing';

    end if;

    return v_result;

end;
$function$;


-- 4. Project or activity custom fields.
--
-- Only active definitions are included.
-- Optional unpopulated fields remain visible.
-- Mutation permissions and snapshot tokens are excluded.

create function private.get_report_custom_fields(
    p_project_id uuid,
    p_activity_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
    v_result jsonb;
begin

    perform private.require_active_project(
        p_project_id
    );

    if p_activity_id is not null then

        perform private.require_active_activity(
            p_project_id,
            p_activity_id
        );

    end if;


    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'definition_id', d.id,
                'field_key', d.field_key,
                'field_label', d.field_label,
                'description', d.description,
                'field_type', d.field_type,
                'field_scope', d.field_scope,
                'is_required', d.is_required,
                'options', d.options,
                'sort_order', d.sort_order,

                'field_value',
                    v.field_value,

                'has_value',
                    v.id is not null,

                'is_locked',
                    coalesce(v.is_locked, false),

                'locked_at', v.locked_at,

                'attachment',

                    case

                        when d.field_type = 'file'
                             and v.id is not null

                        then jsonb_build_object(

                            'attachment_id', a.id,

                            'original_file_name',
                                a.original_file_name,

                            'mime_type', a.mime_type,

                            'file_size_bytes',
                                a.file_size_bytes,

                            'is_available',
                                a.id is not null

                        )

                        else null

                    end

            )

            order by d.sort_order, d.id

        ),

        '[]'::jsonb

    )
    into v_result

    from public.custom_field_definitions d

    left join public.custom_field_values v

        on v.project_id = d.project_id

       and v.field_definition_id = d.id

       and v.activity_id
           is not distinct from p_activity_id

    left join public.attachments a

        on a.id = case

            when d.field_type = 'file'

            then (v.field_value #>> '{}')::uuid

            else null::uuid

        end

       and a.project_id = p_project_id

       and a.activity_id
           is not distinct from p_activity_id

       and a.is_deleted = false

    where d.project_id = p_project_id

      and d.is_active = true

      and (

          (
              p_activity_id is null

              and d.field_scope in (
                  'project',
                  'both'
              )
          )

          or

          (
              p_activity_id is not null

              and d.field_scope in (
                  'activity',
                  'both'
              )
          )

      );

    return v_result;

end;
$function$;


-- 5. Attachment metadata.
--
-- Physical storage paths and signed URLs are deliberately
-- excluded from the report dataset.

create function private.get_report_attachments(
    p_project_id uuid,
    p_activity_id uuid default null
)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $function$

    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'attachment_id', a.id,
                'original_file_name',
                    a.original_file_name,

                'mime_type', a.mime_type,
                'file_size_bytes', a.file_size_bytes,
                'description', a.description,
                'uploaded_at', a.uploaded_at,
                'uploaded_by', a.uploaded_by,
                'uploaded_by_name', p.full_name

            )

            order by a.uploaded_at, a.id

        ),

        '[]'::jsonb

    )

    from public.attachments a

    left join public.profiles p
        on p.id = a.uploaded_by

    where a.project_id = p_project_id

      and a.activity_id
          is not distinct from p_activity_id

      and a.is_deleted = false;

$function$;


-- 6. Detailed activity hierarchy.
--
-- All nondeleted activities are included.
-- Cancelled branches remain visible but are excluded
-- from variance calculations.

create function private.get_report_activity_details(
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
    v_result jsonb;
begin

    v_project :=
        private.require_active_project(p_project_id);

    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Activity report details require a completed project';

    end if;


    with recursive active_activities as materialized (

        select

            a.*,

            row_number() over (

                partition by a.parent_id

                order by a.sort_order, a.id

            )::integer as sibling_position

        from public.activities a

        where a.project_id = p_project_id

          and a.is_deleted = false

    ),

    activity_tree as (

        select

            a.id,

            a.parent_id,

            a.name::text as hierarchy_path,

            0::integer as hierarchy_depth,

            array[a.sibling_position]::integer[]
                as hierarchy_order,

            (a.status = 'cancelled')
                as is_cancelled_branch

        from active_activities a

        where a.parent_id is null


        union all


        select

            c.id,

            c.parent_id,

            (
                t.hierarchy_path || ' / ' || c.name
            )::text,

            t.hierarchy_depth + 1,

            array_append(
                t.hierarchy_order,
                c.sibling_position
            ),

            (
                t.is_cancelled_branch
                or c.status = 'cancelled'
            )

        from active_activities c

        join activity_tree t
            on c.parent_id = t.id

    ),

    variance_rows as materialized (

        select v.*

        from private.get_activity_schedule_variances(
            p_project_id
        ) v

    ),

    report_rows as (

        select

            t.hierarchy_order,

            jsonb_build_object(

                'activity_id', a.id,
                'parent_id', a.parent_id,
                'name', a.name,
                'description', a.description,
                'department', a.department,
                'priority', a.priority,
                'status', a.status,
                'sort_order', a.sort_order,

                'hierarchy_path',
                    t.hierarchy_path,

                'hierarchy_depth',
                    t.hierarchy_depth,

                'hierarchy_order',
                    t.hierarchy_order,

                'is_main_stage',
                    a.parent_id is null,

                'is_leaf',

                    not exists (

                        select 1

                        from active_activities c

                        where c.parent_id = a.id

                    ),

                'is_cancelled_branch',
                    t.is_cancelled_branch,

                'is_variance_eligible',
                    v.activity_id is not null,

                'owner_id', a.owner_id,
                'owner_name', p.full_name,

                'progress',

                    case

                        when t.is_cancelled_branch
                            then null

                        else
                            private.calculate_activity_progress(
                                p_project_id,
                                a.id
                            )

                    end,

                'planned_completion_date',

                    private.get_report_planned_baseline(
                        p_project_id,
                        a.id,
                        'planned_completion'
                    ),

                'actual_completion_date',
                    a.actual_completion_date,

                'variance_days',
                    v.variance_days,

                'variance_status',

                    coalesce(
                        v.variance_status,
                        'not_applicable'
                    ),

                'remarks', a.remarks,

                'custom_fields',

                    private.get_report_custom_fields(
                        p_project_id,
                        a.id
                    ),

                'attachments',

                    private.get_report_attachments(
                        p_project_id,
                        a.id
                    )

            ) as report_data

        from activity_tree t

        join active_activities a
            on a.id = t.id

        left join variance_rows v
            on v.activity_id = a.id

        left join public.profiles p
            on p.id = a.owner_id

    )

    select coalesce(

        jsonb_agg(
            r.report_data
            order by r.hierarchy_order
        ),

        '[]'::jsonb

    )

    into v_result

    from report_rows r;


    -- Detect missing hierarchy records instead of
    -- silently omitting disconnected activities.

    if jsonb_array_length(v_result) <> (

        select count(*)

        from public.activities a

        where a.project_id = p_project_id

          and a.is_deleted = false

    ) then

        raise exception
            using
                errcode = '23514',
                message =
                    'Report activity hierarchy is incomplete';

    end if;

    return v_result;

end;
$function$;


-- 7. Central completed project report dataset.
--
-- This is an internal data builder.
-- Public authorization and snapshot persistence
-- will be implemented in subsequent migrations.

create function private.build_completed_project_report_data(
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

    v_information jsonb;
    v_team jsonb;
    v_closure jsonb;
    v_custom_fields jsonb;
    v_attachments jsonb;
    v_activities jsonb;
    v_variance jsonb;

begin

    v_project :=
        private.require_active_project(p_project_id);

    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Reports are available only for completed projects';

    end if;


    perform private.validate_completed_project_integrity(
        p_project_id
    );


    v_information :=
        private.get_report_project_information(
            p_project_id
        );

    v_team :=
        private.get_report_team_members(
            p_project_id
        );

    v_closure :=
        private.get_report_closure_details(
            p_project_id
        );

    v_custom_fields :=
        private.get_report_custom_fields(
            p_project_id,
            null::uuid
        );

    v_attachments :=
        private.get_report_attachments(
            p_project_id,
            null::uuid
        );

    v_activities :=
        private.get_report_activity_details(
            p_project_id
        );

    v_variance :=
        private.get_schedule_variance_summary(
            p_project_id
        );


    return jsonb_build_object(

        'report_type',
            'completed_project',

        'project_id',
            p_project_id,

        'project',
            v_information,

        'team',
            v_team,

        'closure',
            v_closure,

        'custom_fields',
            v_custom_fields,

        'attachments',
            v_attachments,

        'activities',
            v_activities,

        'schedule_variance',
            v_variance,

        'metadata',

            jsonb_build_object(

                'data_schema_version', 1,

                'timezone', 'Asia/Colombo',

                'calculation_basis', 'calendar_days',

                'planned_date_source',
                    'locked_planned_baselines',

                'activity_count',
                    jsonb_array_length(v_activities),

                'activity_structure',
                    'ordered_flat_hierarchy',

                'includes_cancelled_activities', true,

                'includes_deleted_activities', false

            )

    );

end;
$function$;


-- 8. Restrict internal report functions.

revoke all on function
    private.get_report_project_information(uuid)
from public, anon, authenticated;

revoke all on function
    private.get_report_team_members(uuid)
from public, anon, authenticated;

revoke all on function
    private.get_report_closure_details(uuid)
from public, anon, authenticated;

revoke all on function
    private.get_report_custom_fields(uuid, uuid)
from public, anon, authenticated;

revoke all on function
    private.get_report_attachments(uuid, uuid)
from public, anon, authenticated;

revoke all on function
    private.get_report_activity_details(uuid)
from public, anon, authenticated;

revoke all on function
    private.build_completed_project_report_data(uuid)
from public, anon, authenticated;
