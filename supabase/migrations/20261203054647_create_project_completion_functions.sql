
-- ============================================================
-- Project completion and closure
-- Explicit completion, eligibility validation and Audit History.
-- ============================================================


-- 1. Completion concurrency snapshot.

create function private.get_project_completion_snapshot(
    p_project_id uuid
)
returns text
language sql
stable
security definer
set search_path = ''
as $function$

    select encode(
        sha256(
            convert_to(
                jsonb_build_object(

                    'project', (
                        select to_jsonb(p)
                        from public.projects p
                        where p.id = p_project_id
                    ),

                    'activities', (
                        select coalesce(
                            jsonb_agg(to_jsonb(a) order by a.id),
                            '[]'::jsonb
                        )
                        from public.activities a
                        where a.project_id = p_project_id
                          and a.is_deleted = false
                    ),

                    'definitions', (
                        select coalesce(
                            jsonb_agg(to_jsonb(d) order by d.id),
                            '[]'::jsonb
                        )
                        from public.custom_field_definitions d
                        where d.project_id = p_project_id
                    ),

                    'values', (
                        select coalesce(
                            jsonb_agg(to_jsonb(v) order by v.id),
                            '[]'::jsonb
                        )
                        from public.custom_field_values v
                        where v.project_id = p_project_id
                    ),

                    'value_revisions', (
                        select coalesce(
                            jsonb_agg(
                                to_jsonb(r)
                                order by
                                    r.field_definition_id,
                                    r.activity_id
                            ),
                            '[]'::jsonb
                        )
                        from private.custom_field_value_revisions r
                        where r.project_id = p_project_id
                    ),

                    'attachments', (
                        select coalesce(
                            jsonb_agg(to_jsonb(a) order by a.id),
                            '[]'::jsonb
                        )
                        from public.attachments a
                        where a.project_id = p_project_id
                    ),

                    'closure', (
                        select to_jsonb(c)
                        from public.project_closure_details c
                        where c.project_id = p_project_id
                    )

                )::text,
                'UTF8'
            )
        ),
        'hex'
    );

$function$;


-- 2. Identify outstanding completion requirements.

create function private.get_project_completion_blockers(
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
    v_blockers jsonb := '[]'::jsonb;
    v_incomplete jsonb;
    v_eligible_count bigint;

begin

    v_project :=
        private.require_active_project(p_project_id);


    -- Completed and cancelled projects cannot
    -- enter the completion workflow.

    if v_project.status in ('completed', 'cancelled') then

        v_blockers := v_blockers || jsonb_build_array(
            jsonb_build_object(
                'code', 'invalid_project_status',
                'message',
                    'Completed or cancelled projects cannot be completed again'
            )
        );

    end if;


    -- Require at least one eligible activity.

    select count(*)
    into v_eligible_count
    from private.get_eligible_activities(p_project_id);

    if v_eligible_count = 0 then

        v_blockers := v_blockers || jsonb_build_array(
            jsonb_build_object(
                'code', 'no_eligible_activities',
                'message',
                    'The project must contain at least one eligible activity'
            )
        );

    end if;


    -- All eligible activities, including parent stages,
    -- must be explicitly completed.

    select coalesce(

        jsonb_agg(

            jsonb_build_object(
                'activity_id', a.id,
                'activity_name', a.name,
                'hierarchy_path',
                    private.get_activity_hierarchy_path(a.id),
                'status', a.status,
                'actual_completion_date',
                    a.actual_completion_date
            )

            order by a.sort_order, a.id

        ),

        '[]'::jsonb

    )

    into v_incomplete

    from private.get_eligible_activities(p_project_id) e

    join public.activities a
        on a.id = e.id

    where a.status <> 'completed'
       or a.actual_completion_date is null;


    if jsonb_array_length(v_incomplete) > 0 then

        v_blockers := v_blockers || jsonb_build_array(
            jsonb_build_object(
                'code', 'incomplete_activities',
                'message',
                    'All eligible activities must be completed',
                'count',
                    jsonb_array_length(v_incomplete),
                'activities',
                    v_incomplete
            )
        );

    end if;


    -- Validate required custom field integrity.

    begin

        perform private.validate_required_custom_fields(
            p_project_id,
            null::uuid
        );

    exception

        when sqlstate '22023'
          or sqlstate '23514' then

            v_blockers := v_blockers || jsonb_build_array(
                jsonb_build_object(
                    'code', 'required_custom_fields',
                    'message', SQLERRM
                )
            );

    end;


    -- Closure must be created through the completion RPC.

    if exists (
        select 1
        from public.project_closure_details c
        where c.project_id = p_project_id
    ) then

        v_blockers := v_blockers || jsonb_build_array(
            jsonb_build_object(
                'code', 'closure_already_exists',
                'message',
                    'A closure record already exists for this project'
            )
        );

    end if;


    return v_blockers;

end;
$function$;


-- 3. Validate closure form input.

create function private.validate_project_closure_input(
    p_closure jsonb
)
returns void
language plpgsql
immutable
set search_path = ''
as $function$
declare

    v_field record;

begin

    if p_closure is null
       or jsonb_typeof(p_closure) <> 'object'
    then

        raise exception
            using
                errcode = '22023',
                message = 'Closure details must be a JSON object';

    end if;


    for v_field in
        select key, value
        from jsonb_each(p_closure)
    loop

        if v_field.key not in (
            'executive_summary',
            'achievements',
            'challenges',
            'lessons_learned',
            'recommendations',
            'final_remarks'
        ) then

            raise exception
                using
                    errcode = '22023',
                    message = format(
                        'Unsupported closure field: %s',
                        v_field.key
                    );

        end if;


        if jsonb_typeof(v_field.value)
            not in ('string', 'null')
        then

            raise exception
                using
                    errcode = '22023',
                    message = format(
                        'Closure field %s must be text',
                        v_field.key
                    );

        end if;


        if char_length(
            v_field.value #>> '{}'
        ) > 20000 then

            raise exception
                using
                    errcode = '22023',
                    message = format(
                        'Closure field %s exceeds 20000 characters',
                        v_field.key
                    );

        end if;

    end loop;

end;
$function$;


-- 4. Retrieve project completion eligibility.

create function public.get_project_completion_eligibility(
    p_project_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;
    v_project public.projects;
    v_blockers jsonb;
    v_can_manage boolean;
    v_latest_actual_date date;

begin

    v_user_id := private.require_active_user();

    if not private.can_access_project(p_project_id) then

        raise exception
            using
                errcode = '42501',
                message = 'Project access denied';

    end if;

    v_project :=
        private.require_active_project(p_project_id);

    v_can_manage :=
        private.can_manage_project(p_project_id);

    v_blockers :=
        private.get_project_completion_blockers(
            p_project_id
        );


    select max(a.actual_completion_date)
    into v_latest_actual_date

    from private.get_eligible_activities(p_project_id) e

    join public.activities a
        on a.id = e.id;


    return jsonb_build_object(

        'project_id', p_project_id,

        'project_name', v_project.name,

        'status', v_project.status,

        'overall_progress',
            private.calculate_project_progress(
                p_project_id
            ),

        'planned_completion_date',
            v_project.planned_completion_date,

        'actual_start_date',
            v_project.actual_start_date,

        'actual_completion_date',
            v_project.actual_completion_date,

        'latest_activity_completion_date',
            v_latest_actual_date,

        'maximum_actual_completion_date',
            private.application_today(),

        'can_manage_project',
            v_can_manage,

        'is_eligible',
            jsonb_array_length(v_blockers) = 0,

        'can_complete',
            v_can_manage
            and jsonb_array_length(v_blockers) = 0,

        'blocker_count',
            jsonb_array_length(v_blockers),

        'blockers',
            v_blockers,

        'snapshot_token',
            case
                when v_can_manage then
                    private.get_project_completion_snapshot(
                        p_project_id
                    )
                else null
            end

    );

end;
$function$;


-- 5. Atomically complete the project.

create function public.complete_project(
    p_project_id uuid,
    p_actual_completion_date date,
    p_closure jsonb,
    p_expected_snapshot_token text,
    p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;
    v_project public.projects;
    v_closure public.project_closure_details;

    v_blockers jsonb;
    v_current_token text;
    v_latest_actual_date date;

    v_previous_reason text;
    v_reason text;

begin

    -- Authorize and serialize the project mutation.

    v_user_id :=
        private.begin_project_mutation(p_project_id);


    select p.*
    into strict v_project
    from public.projects p
    where p.id = p_project_id
    for update;


    -- Validate concurrency snapshot.

    v_current_token :=
        private.get_project_completion_snapshot(
            p_project_id
        );

    perform private.validate_custom_field_snapshot(
        v_current_token,
        p_expected_snapshot_token
    );


    -- Recheck completion eligibility.

    v_blockers :=
        private.get_project_completion_blockers(
            p_project_id
        );

    if jsonb_array_length(v_blockers) > 0 then

        raise exception
            using
                errcode = '23514',
                message =
                    'Project completion requirements are not satisfied',
                detail = v_blockers::text;

    end if;


    -- Validate the manually entered completion date.

    if p_actual_completion_date is null then

        raise exception
            using
                errcode = '22023',
                message = 'Actual completion date is required';

    end if;


    perform private.validate_actual_dates(
        v_project.actual_start_date,
        p_actual_completion_date
    );


    select max(a.actual_completion_date)
    into v_latest_actual_date

    from private.get_eligible_activities(p_project_id) e

    join public.activities a
        on a.id = e.id;


    if v_latest_actual_date is not null

       and p_actual_completion_date
           < v_latest_actual_date

    then

        raise exception
            using
                errcode = '22023',
                message =
                    'Project completion cannot precede the latest eligible activity completion date';

    end if;


    -- Validate closure details.

    perform private.validate_project_closure_input(
        p_closure
    );

    if nullif(
        btrim(p_closure ->> 'executive_summary'),
        ''
    ) is null then

        raise exception
            using
                errcode = '22023',
                message = 'Executive summary is required';

    end if;


    -- Set transaction audit context.

    v_previous_reason :=
        private.get_audit_reason();

    v_reason := coalesce(
        nullif(btrim(p_reason), ''),
        'Project completed and formally closed'
    );

    perform private.set_audit_reason(v_reason);


    -- Create the closure record.

    insert into public.project_closure_details (

        project_id,
        executive_summary,
        achievements,
        challenges,
        lessons_learned,
        recommendations,
        final_remarks,
        closed_by,
        closed_at,
        updated_by

    )

    values (

        p_project_id,

        btrim(p_closure ->> 'executive_summary'),

        nullif(btrim(p_closure ->> 'achievements'), ''),

        nullif(btrim(p_closure ->> 'challenges'), ''),

        nullif(btrim(p_closure ->> 'lessons_learned'), ''),

        nullif(btrim(p_closure ->> 'recommendations'), ''),

        nullif(btrim(p_closure ->> 'final_remarks'), ''),

        v_user_id,

        clock_timestamp(),

        v_user_id

    )

    returning *
    into strict v_closure;


    -- Complete the project.
    -- Planned dates are deliberately not modified.

    update public.projects
    set

        status = 'completed',

        actual_completion_date =
            p_actual_completion_date,

        updated_by = v_user_id

    where id = p_project_id

    returning *
    into strict v_project;


    -- Verify final required field integrity.

    perform private.enforce_project_required_custom_fields(
        p_project_id
    );


    perform private.set_audit_reason(
        v_previous_reason
    );


    return jsonb_build_object(

        'project_id', p_project_id,

        'completed', true,

        'status', v_project.status,

        'overall_progress',
            private.calculate_project_progress(
                p_project_id
            ),

        'project',
            to_jsonb(v_project),

        'closure',
            to_jsonb(v_closure),

        'report_eligible', true

    );

end;
$function$;


-- 6. Retrieve saved closure information.

create function public.get_project_closure_details(
    p_project_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;
    v_project public.projects;
    v_closure public.project_closure_details;
    v_exists boolean;

begin

    v_user_id := private.require_active_user();

    if not private.can_access_project(p_project_id) then

        raise exception
            using
                errcode = '42501',
                message = 'Project access denied';

    end if;


    v_project :=
        private.require_active_project(p_project_id);


    select c.*
    into v_closure
    from public.project_closure_details c
    where c.project_id = p_project_id;

    v_exists := found;


    return jsonb_build_object(

        'project_id', p_project_id,

        'status', v_project.status,

        'has_closure', v_exists,

        'closure',
            case
                when v_exists then to_jsonb(v_closure)
                else null
            end,

        'can_edit_closure',
            v_exists
            and v_project.status = 'completed'
            and private.can_manage_project(p_project_id),

        'report_eligible',
            v_exists
            and v_project.status = 'completed'

    );

end;
$function$;


-- 7. Update closure narrative after completion.
--
-- Original closure actor and timestamp remain unchanged.

create function public.update_project_closure_details(
    p_project_id uuid,
    p_changes jsonb,
    p_expected_updated_at timestamptz,
    p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;
    v_project public.projects;

    v_current public.project_closure_details;
    v_next public.project_closure_details;

    v_reason text;
    v_previous_reason text;

begin

    v_user_id :=
        private.begin_project_mutation(p_project_id);

    v_project :=
        private.require_active_project(p_project_id);


    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Closure details can only be edited for completed projects';

    end if;


    v_reason :=
        private.require_deletion_reason(p_reason);


    perform private.validate_project_closure_input(
        p_changes
    );


    select c.*
    into strict v_current
    from public.project_closure_details c
    where c.project_id = p_project_id
    for update;


    if p_expected_updated_at is null

       or v_current.updated_at
          is distinct from p_expected_updated_at

    then

        raise exception
            using
                errcode = '40001',
                message =
                    'Closure details have changed. Refresh and try again.';

    end if;


    v_next := v_current;


    if p_changes ? 'executive_summary' then

        v_next.executive_summary :=
            nullif(
                btrim(p_changes ->> 'executive_summary'),
                ''
            );

    end if;


    if p_changes ? 'achievements' then

        v_next.achievements :=
            nullif(
                btrim(p_changes ->> 'achievements'),
                ''
            );

    end if;


    if p_changes ? 'challenges' then

        v_next.challenges :=
            nullif(
                btrim(p_changes ->> 'challenges'),
                ''
            );

    end if;


    if p_changes ? 'lessons_learned' then

        v_next.lessons_learned :=
            nullif(
                btrim(p_changes ->> 'lessons_learned'),
                ''
            );

    end if;


    if p_changes ? 'recommendations' then

        v_next.recommendations :=
            nullif(
                btrim(p_changes ->> 'recommendations'),
                ''
            );

    end if;


    if p_changes ? 'final_remarks' then

        v_next.final_remarks :=
            nullif(
                btrim(p_changes ->> 'final_remarks'),
                ''
            );

    end if;


    if nullif(
        btrim(v_next.executive_summary),
        ''
    ) is null then

        raise exception
            using
                errcode = '22023',
                message = 'Executive summary is required';

    end if;


    -- Avoid unnecessary updates and audit entries.

    if to_jsonb(v_next) = to_jsonb(v_current) then

        return public.get_project_closure_details(
            p_project_id
        ) || jsonb_build_object('changed', false);

    end if;


    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(v_reason);


    update public.project_closure_details
    set

        executive_summary = v_next.executive_summary,

        achievements = v_next.achievements,

        challenges = v_next.challenges,

        lessons_learned = v_next.lessons_learned,

        recommendations = v_next.recommendations,

        final_remarks = v_next.final_remarks,

        updated_by = v_user_id

    where project_id = p_project_id;


    perform private.set_audit_reason(
        v_previous_reason
    );


    return public.get_project_closure_details(
        p_project_id
    ) || jsonb_build_object('changed', true);

end;
$function$;


-- 8. Restrict execution until Phase 04G.

revoke all on function
    private.get_project_completion_snapshot(uuid)
from public, anon, authenticated;

revoke all on function
    private.get_project_completion_blockers(uuid)
from public, anon, authenticated;

revoke all on function
    private.validate_project_closure_input(jsonb)
from public, anon, authenticated;

revoke all on function
    public.get_project_completion_eligibility(uuid)
from public, anon, authenticated;

revoke all on function
    public.complete_project(
        uuid,
        date,
        jsonb,
        text,
        text
    )
from public, anon, authenticated;

revoke all on function
    public.get_project_closure_details(uuid)
from public, anon, authenticated;

revoke all on function
    public.update_project_closure_details(
        uuid,
        jsonb,
        timestamptz,
        text
    )
from public, anon, authenticated;
