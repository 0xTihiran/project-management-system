-- Add descriptive responsibility without changing owner authorization.
alter table public.activities add column responsible text;
alter table public.activities add constraint activities_responsible_length check (responsible is null or char_length(responsible) between 1 and 250);
create function private.normalize_responsible(p_value jsonb) returns text
language plpgsql immutable set search_path = '' as $$
declare v text;
begin
 if p_value is null or p_value = 'null'::jsonb then return null; end if;
 if jsonb_typeof(p_value) <> 'string' then raise exception 'Responsible must be text' using errcode = '22023'; end if;
 v := nullif(btrim(p_value #>> '{}'), '');
 if char_length(v) > 250 then raise exception 'Responsible must not exceed 250 characters' using errcode = '22023'; end if;
 return v;
end;
$$;
revoke all on function private.normalize_responsible(jsonb) from public, anon, authenticated;
create or replace function private.insert_activity_tree(p_project_id uuid, p_parent_id uuid, p_activities jsonb, p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare

    v_activity jsonb;
    v_children jsonb;

    v_activity_id uuid;
    v_upload_id uuid;
    v_owner_id uuid;

    v_status public.activity_status;
    v_priority public.priority_level;

    v_progress numeric;

    v_planned_date date;
    v_actual_date date;

    v_sort_order integer;

begin

    -- Validate the activity array.

    perform private.require_json_array(
        p_activities,
        'Activities'
    );

    -- Empty arrays remain valid for initial project creation.

    if jsonb_array_length(p_activities) = 0 then
        return;
    end if;

    -- Serialize project structural changes.

    perform private.lock_project_structure(
        p_project_id
    );

    -- Validate the project and complete parent hierarchy.

    perform private.validate_activity_creation_context(
        p_project_id,
        p_parent_id
    );

    -- Append after existing active siblings.

    v_sort_order :=
        private.get_next_activity_sort_order(
            p_project_id,
            p_parent_id
        );

    for v_activity in

        select x.value
        from jsonb_array_elements(p_activities)
            with ordinality as x(value, position)
        order by x.position

    loop

        perform private.require_json_object(
            v_activity,
            'Activity'
        );

        -- =============================================
        -- 1. Nested children
        -- =============================================

        v_children := coalesce(
            v_activity -> 'children',
            '[]'::jsonb
        );

        perform private.require_json_array(
            v_children,
            'Activity children'
        );

        -- =============================================
        -- 2. Status and priority
        -- =============================================

        v_status := coalesce(
            v_activity ->> 'status',
            'not_started'
        )::public.activity_status;

        v_priority := coalesce(
            v_activity ->> 'priority',
            'medium'
        )::public.priority_level;

        -- Prevent creation of new children under
        -- completed or cancelled activity branches.

        if v_status in ('completed', 'cancelled')
           and jsonb_array_length(v_children) > 0
        then

            raise exception
                'Completed or cancelled activities cannot contain newly created children'
                using errcode = '22023';

        end if;

        -- =============================================
        -- 3. Planned and actual dates
        -- =============================================

        v_planned_date := private.parse_input_date(
            v_activity ->> 'planned_completion_date',
            'Activity planned completion date',
            true
        );

        v_actual_date := private.parse_input_date(
            v_activity ->> 'actual_completion_date',
            'Activity actual completion date'
        );

        perform private.validate_actual_dates(
            null::date,
            v_actual_date
        );

        -- =============================================
        -- 4. Activity progress
        -- =============================================

        v_progress := private.validate_progress(
            coalesce(
                (v_activity ->> 'progress')::numeric,
                0
            )
        );

        if v_status = 'completed' then

            if v_actual_date is null then

                raise exception
                    'Completed activity requires an actual completion date'
                    using errcode = '22023';

            end if;

            v_progress := 100;

        elsif jsonb_array_length(v_children) > 0 then

            -- Parent progress is calculated
            -- from eligible descendant activities.

            v_progress := 0;

        end if;

        -- =============================================
        -- 5. Activity owner validation
        -- =============================================

        v_owner_id :=
            (v_activity ->> 'owner_id')::uuid;

        if v_owner_id is not null then

            perform private.validate_assigned_user(
                v_owner_id
            );

            if not exists (

                select 1
                from public.projects p
                where p.id = p_project_id
                  and (
                      p.project_manager_id = v_owner_id

                      or exists (

                          select 1
                          from public.project_members m
                          where m.project_id = p.id
                            and m.user_id = v_owner_id
                            and m.is_active = true

                      )
                  )

            ) then

                raise exception
                    'Activity owner must belong to the project'
                    using errcode = '22023';

            end if;

        end if;

        -- =============================================
        -- 6. Insert the activity
        -- =============================================

        insert into public.activities (
            id,
            project_id,
            parent_id,
            name,
            description,
            sort_order,
            owner_id,
            responsible,
            department,
            priority,
            status,
            progress,
            planned_completion_date,
            actual_completion_date,
            remarks,
            created_by,
            updated_by
        )
        values (
            coalesce((v_activity ->> 'pending_activity_id')::uuid, gen_random_uuid()),
            p_project_id,
            p_parent_id,
            private.require_record_name(
                v_activity ->> 'name'
            ),
            v_activity ->> 'description',
            v_sort_order,
            v_owner_id,
            private.normalize_responsible(v_activity -> 'responsible'),
            v_activity ->> 'department',
            v_priority,
            v_status,
            v_progress,
            v_planned_date,
            v_actual_date,
            v_activity ->> 'remarks',
            p_user_id,
            p_user_id
        )
        returning id into v_activity_id;

        -- =============================================
        -- 7. Initialize custom field values
        -- =============================================

        for v_upload_id in
            select (x.value #>> '{}')::uuid
            from jsonb_array_elements(coalesce(v_activity -> 'pending_upload_ids', '[]'::jsonb)) x(value)
        loop
            update private.attachment_upload_reservations
            set activity_id = v_activity_id, pending_activity_id = null
            where id = v_upload_id and project_id = p_project_id
              and requested_by = p_user_id and pending_activity_id = v_activity_id
              and finalized_at is null and cancelled_at is null and expires_at > clock_timestamp();
            if not found then
                raise exception 'Invalid pending activity upload' using errcode = '42501';
            end if;
            perform public.finalize_attachment_upload(v_upload_id, null, null, null);
        end loop;
        perform private.initialize_custom_field_values(
            p_project_id,
            v_activity_id,
            coalesce(
                v_activity -> 'custom_fields',
                '{}'::jsonb
            ),
            p_user_id
        );

        -- =============================================
        -- 8. Recursively insert nested sub-parts
        -- =============================================

        if jsonb_array_length(v_children) > 0 then

            perform private.insert_activity_tree(
                p_project_id,
                v_activity_id,
                v_children,
                p_user_id
            );

        end if;

        -- =============================================
        -- 9. Advance sibling position
        -- =============================================

        v_sort_order := v_sort_order + 1;

    end loop;

end;
$function$;

create or replace function private.validate_activity_update_fields(
    p_changes jsonb
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare

    v_key text;
    v_value jsonb;

begin

    perform private.require_json_object(
        p_changes,
        'Activity changes'
    );

    for v_key, v_value in

        select key, value
        from jsonb_each(p_changes)

    loop

        -- Permanently locked planned date.

        if v_key = 'planned_completion_date' then

            raise exception
                'Activity planned completion date is permanently locked'
                using errcode = '23514';

        end if;

        -- Explicit editable field allowlist.

        if v_key not in (
            'name',
            'description',
            'owner_id',
            'responsible',
            'department',
            'priority',
            'status',
            'progress',
            'actual_completion_date',
            'remarks'
        ) then

            raise exception
                'Activity field "%" cannot be updated through this operation',
                v_key
                using errcode = '22023';

        end if;

        -- Progress must be a JSON number.

        if v_key = 'progress' then

            if jsonb_typeof(v_value)
               is distinct from 'number'
            then

                raise exception
                    'Activity progress must be numeric'
                    using errcode = '22023';

            end if;

        else

            -- Other editable fields accept strings
            -- or JSON null, subject to field validation.

            if jsonb_typeof(v_value)
               not in ('string', 'null')
            then

                raise exception
                    'Activity field "%" must be a string or null',
                    v_key
                    using errcode = '22023';

            end if;

        end if;

    end loop;

end;
$$;

create or replace function public.update_activity(
    p_project_id uuid,
    p_activity_id uuid,
    p_changes jsonb,
    p_expected_updated_at timestamptz,
    p_reason text default null
)
returns public.activities
language plpgsql
security definer
set search_path = ''
as $$
declare

    v_user_id uuid;

    v_existing public.activities%rowtype;
    v_updated public.activities%rowtype;

    v_previous_reason text;

begin

    -- =============================================
    -- 1. Authentication and project locking
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    -- =============================================
    -- 2. Retrieve and lock the active activity
    -- =============================================

    perform private.require_active_activity(
        p_project_id,
        p_activity_id
    );

    select a.*
    into strict v_existing

    from public.activities a

    where a.id = p_activity_id
      and a.project_id = p_project_id
      and a.is_deleted = false

    for update;

    -- =============================================
    -- 3. Optimistic concurrency validation
    -- =============================================

    if p_expected_updated_at is null then

        raise exception
            'Expected activity update timestamp is required'
            using errcode = '22023';

    end if;

    if v_existing.updated_at
       is distinct from p_expected_updated_at
    then

        raise exception
            'Activity has been modified. Reload the latest record before saving'
            using errcode = '40001';

    end if;

    -- =============================================
    -- 4. Validate editable fields
    -- =============================================

    perform private.validate_activity_update_fields(
        p_changes
    );

    -- Preserve all unspecified fields.

    v_updated := v_existing;

    -- =============================================
    -- 5. Apply submitted changes
    -- =============================================

    if p_changes ? 'name' then

        v_updated.name :=
            private.require_record_name(
                p_changes ->> 'name'
            );

    end if;

    if p_changes ? 'description' then

        v_updated.description :=
            p_changes ->> 'description';

    end if;

    if p_changes ? 'owner_id' then

        v_updated.owner_id :=
            (p_changes ->> 'owner_id')::uuid;

    end if;

    if p_changes ? 'responsible' then
        v_updated.responsible := private.normalize_responsible(p_changes -> 'responsible');
    end if;

    if p_changes ? 'department' then

        v_updated.department :=
            p_changes ->> 'department';

    end if;

    if p_changes ? 'priority' then

        v_updated.priority :=
            (p_changes ->> 'priority')
                ::public.priority_level;

    end if;

    if p_changes ? 'status' then

        v_updated.status :=
            (p_changes ->> 'status')
                ::public.activity_status;

    end if;

    if p_changes ? 'progress' then

        v_updated.progress :=
            private.validate_progress(
                (p_changes ->> 'progress')::numeric
            );

    end if;

    if p_changes ? 'actual_completion_date' then

        v_updated.actual_completion_date :=
            private.parse_input_date(
                p_changes ->> 'actual_completion_date',
                'Activity actual completion date'
            );

    end if;

    if p_changes ? 'remarks' then

        v_updated.remarks :=
            p_changes ->> 'remarks';

    end if;

    -- =============================================
    -- 6. Validate resulting activity state
    -- =============================================

    v_updated :=
        private.validate_activity_update_state(
            v_existing,
            v_updated,
            p_changes
        );

    -- =============================================
    -- 7. Skip unnecessary database updates
    -- =============================================

    if coalesce(

        cardinality(
            private.get_changed_fields(
                to_jsonb(v_existing),
                to_jsonb(v_updated)
            )
        ),

        0

    ) = 0 then

        return v_existing;

    end if;

    -- =============================================
    -- 8. Prepare Audit History context
    -- =============================================

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(

        coalesce(
            nullif(btrim(p_reason), ''),
            'Activity information updated'
        )

    );

    -- =============================================
    -- 9. Update only authorized fields
    -- =============================================

    update public.activities

    set

        name = v_updated.name,

        description = v_updated.description,

        owner_id = v_updated.owner_id,
        responsible = v_updated.responsible,

        department = v_updated.department,

        priority = v_updated.priority,

        status = v_updated.status,

        progress = v_updated.progress,

        actual_completion_date =
            v_updated.actual_completion_date,

        remarks = v_updated.remarks,

        updated_by = v_user_id

    where id = p_activity_id
      and project_id = p_project_id
      and is_deleted = false

    returning *
    into strict v_updated;

    -- Existing database triggers maintain updated_at
    -- and automatically generate Audit History.

    -- =============================================
    -- 10. Restore audit context
    -- =============================================

    perform private.set_audit_reason(
        v_previous_reason
    );

    -- Return the latest complete activity record.

    return v_updated;

end;
$$;

create or replace function public.get_project_activities(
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
                'responsible', a.responsible,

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
