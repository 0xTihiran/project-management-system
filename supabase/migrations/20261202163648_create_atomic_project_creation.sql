
-- =====================================================
-- Atomic project creation
-- =====================================================

-- Validate JSON object structure.

create function private.require_json_object(
    p_value jsonb,
    p_label text
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
    if jsonb_typeof(p_value)
       is distinct from 'object'
    then
        raise exception '% must be a JSON object', p_label
            using errcode = '22023';
    end if;
end;
$$;

-- Validate JSON array structure.

create function private.require_json_array(
    p_value jsonb,
    p_label text
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
    if jsonb_typeof(p_value)
       is distinct from 'array'
    then
        raise exception '% must be a JSON array', p_label
            using errcode = '22023';
    end if;
end;
$$;

-- Validate dates using a consistent format.

create function private.parse_input_date(
    p_value text,
    p_label text,
    p_required boolean default false
)
returns date
language plpgsql
immutable
set search_path = ''
as $$
begin
    if p_value is null or btrim(p_value) = '' then

        if p_required then
            raise exception '% is required', p_label
                using errcode = '22023';
        end if;

        return null;
    end if;

    if p_value !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
        raise exception '% must use YYYY-MM-DD format',
            p_label
            using errcode = '22023';
    end if;

    return p_value::date;
end;
$$;

-- Validate active user assignments.

create function private.validate_assigned_user(
    p_user_id uuid
)
returns void
language plpgsql
stable
set search_path = ''
as $$
begin
    if p_user_id is null then
        raise exception 'Assigned user ID is required'
            using errcode = '22023';
    end if;

    if not exists (
        select 1
        from public.profiles p
        where p.id = p_user_id
          and p.is_active = true
    ) then
        raise exception 'Assigned user must have an active profile'
            using errcode = '22023';
    end if;
end;
$$;


-- =====================================================
-- Recursive activity tree creation
-- =====================================================

create function private.insert_activity_tree(
    p_project_id uuid,
    p_parent_id uuid,
    p_activities jsonb,
    p_user_id uuid
)
returns void
language plpgsql
set search_path = ''
as $$
declare
    v_activity jsonb;
    v_children jsonb;
    v_activity_id uuid;
    v_owner_id uuid;
    v_status public.activity_status;
    v_priority public.priority_level;
    v_progress numeric;
    v_planned_date date;
    v_actual_date date;
    v_sort_order integer := 0;
begin
    perform private.require_json_array(
        p_activities,
        'Activities'
    );

    for v_activity in
        select value
        from jsonb_array_elements(p_activities)
    loop

        perform private.require_json_object(
            v_activity,
            'Activity'
        );

        v_children := coalesce(
            v_activity -> 'children',
            '[]'::jsonb
        );

        perform private.require_json_array(
            v_children,
            'Activity children'
        );

        v_status := coalesce(
            v_activity ->> 'status',
            'not_started'
        )::public.activity_status;

        v_priority := coalesce(
            v_activity ->> 'priority',
            'medium'
        )::public.priority_level;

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

            -- Parent progress is calculated from descendants.
            v_progress := 0;

        end if;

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

        insert into public.activities (
            project_id,
            parent_id,
            name,
            description,
            sort_order,
            owner_id,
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
            p_project_id,
            p_parent_id,
            private.require_record_name(
                v_activity ->> 'name'
            ),
            v_activity ->> 'description',
            v_sort_order,
            v_owner_id,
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

        -- Insert activity-level custom field values.

        perform private.initialize_custom_field_values(
            p_project_id,
            v_activity_id,
            coalesce(
                v_activity -> 'custom_fields',
                '{}'::jsonb
            ),
            p_user_id
        );

        -- Recursively create nested sub-parts.

        if jsonb_array_length(v_children) > 0 then

            perform private.insert_activity_tree(
                p_project_id,
                v_activity_id,
                v_children,
                p_user_id
            );

        end if;

        v_sort_order := v_sort_order + 1;

    end loop;
end;
$$;


-- =====================================================
-- Initialize project team members
-- =====================================================

create function private.initialize_project_team(
    p_project_id uuid,
    p_members jsonb,
    p_user_id uuid
)
returns void
language plpgsql
set search_path = ''
as $$
declare
    v_member jsonb;
    v_member_id uuid;
begin
    perform private.require_json_array(
        p_members,
        'Team members'
    );

    for v_member in
        select value
        from jsonb_array_elements(p_members)
    loop

        perform private.require_json_object(
            v_member,
            'Team member'
        );

        v_member_id :=
            (v_member ->> 'user_id')::uuid;

        perform private.validate_assigned_user(
            v_member_id
        );

        -- The creating Project Manager already has access.

        if v_member_id = p_user_id then
            continue;
        end if;

        insert into public.project_members (
            project_id,
            user_id,
            assigned_by,
            is_active
        )
        values (
            p_project_id,
            v_member_id,
            p_user_id,
            true
        );

    end loop;
end;
$$;


-- =====================================================
-- Initialize project deadline reminders
-- =====================================================

create function private.initialize_project_reminders(
    p_project_id uuid,
    p_settings jsonb,
    p_user_id uuid
)
returns void
language plpgsql
set search_path = ''
as $$
declare
    v_reminder_days integer;
begin
    perform private.require_json_object(
        p_settings,
        'Reminder settings'
    );

    v_reminder_days := coalesce(
        (p_settings ->> 'reminder_days')::integer,
        7
    );

    if v_reminder_days < 1
       or v_reminder_days > 365
    then
        raise exception
            'Reminder period must be between 1 and 365 days'
            using errcode = '22023';
    end if;

    insert into public.project_reminder_settings (
        project_id,
        is_enabled,
        reminder_days,
        notify_due_soon,
        notify_due_today,
        notify_overdue,
        updated_by
    )
    values (
        p_project_id,
        coalesce(
            (p_settings ->> 'enabled')::boolean,
            true
        ),
        v_reminder_days,
        coalesce(
            (p_settings ->> 'notify_due_soon')::boolean,
            true
        ),
        coalesce(
            (p_settings ->> 'notify_due_today')::boolean,
            true
        ),
        coalesce(
            (p_settings ->> 'notify_overdue')::boolean,
            true
        ),
        p_user_id
    );
end;
$$;


-- =====================================================
-- Initialize custom field definitions
-- =====================================================

create function private.initialize_custom_field_definitions(
    p_project_id uuid,
    p_definitions jsonb,
    p_user_id uuid
)
returns void
language plpgsql
set search_path = ''
as $$
declare
    v_definition jsonb;
    v_type public.custom_field_type;
    v_options jsonb;
    v_sort_order integer := 0;
begin
    perform private.require_json_array(
        p_definitions,
        'Custom field definitions'
    );

    for v_definition in
        select value
        from jsonb_array_elements(p_definitions)
    loop

        perform private.require_json_object(
            v_definition,
            'Custom field definition'
        );

        v_type :=
            (v_definition ->> 'field_type')
            ::public.custom_field_type;

        v_options := coalesce(
            v_definition -> 'options',
            '[]'::jsonb
        );

        perform private.require_json_array(
            v_options,
            'Custom field options'
        );

        if exists (
            select 1
            from jsonb_array_elements(v_options) o(value)
            where jsonb_typeof(o.value) <> 'string'
               or btrim(o.value #>> '{}') = ''
        ) then
            raise exception
                'Custom field options must be non-empty strings'
                using errcode = '22023';
        end if;

        insert into public.custom_field_definitions (
            project_id,
            field_key,
            field_label,
            description,
            field_type,
            field_scope,
            is_required,
            options,
            sort_order,
            created_by,
            updated_by
        )
        values (
            p_project_id,
            v_definition ->> 'field_key',
            private.require_record_name(
                v_definition ->> 'field_label'
            ),
            v_definition ->> 'description',
            v_type,
            coalesce(
                v_definition ->> 'field_scope',
                'project'
            )::public.custom_field_scope,
            coalesce(
                (v_definition ->> 'is_required')::boolean,
                false
            ),
            v_options,
            v_sort_order,
            p_user_id,
            p_user_id
        );

        v_sort_order := v_sort_order + 1;

    end loop;
end;
$$;


-- =====================================================
-- Custom field value validation
-- =====================================================

create function private.validate_custom_field_input(
    p_type public.custom_field_type,
    p_value jsonb,
    p_options jsonb
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
    v_text text;
    v_number numeric;
begin
    if p_value is null
       or p_value = 'null'::jsonb
    then
        raise exception 'Custom field value cannot be null'
            using errcode = '22023';
    end if;

    v_text := p_value #>> '{}';

    case p_type

        when 'text', 'textarea' then

            if jsonb_typeof(p_value) <> 'string' then
                raise exception 'Text value required'
                    using errcode = '22023';
            end if;

        when 'number' then

            if jsonb_typeof(p_value) <> 'number' then
                raise exception 'Numeric value required'
                    using errcode = '22023';
            end if;

        when 'percentage' then

            if jsonb_typeof(p_value) <> 'number' then
                raise exception 'Numeric percentage required'
                    using errcode = '22023';
            end if;

            v_number := v_text::numeric;

            if v_number < 0 or v_number > 100 then
                raise exception
                    'Percentage must be between 0 and 100'
                    using errcode = '22023';
            end if;

        when 'date', 'planned_date' then

            if jsonb_typeof(p_value) <> 'string' then
                raise exception 'Date string required'
                    using errcode = '22023';
            end if;

            perform private.parse_input_date(
                v_text,
                'Custom field date',
                true
            );

        when 'checkbox' then

            if jsonb_typeof(p_value) <> 'boolean' then
                raise exception 'Boolean value required'
                    using errcode = '22023';
            end if;

        when 'select' then

            if jsonb_typeof(p_value) <> 'string'
               or not (p_options @> jsonb_build_array(p_value))
            then
                raise exception 'Invalid selected option'
                    using errcode = '22023';
            end if;

        when 'multi_select' then

            perform private.require_json_array(
                p_value,
                'Multi-select value'
            );

            if exists (
                select 1
                from jsonb_array_elements(p_value) o(value)
                where jsonb_typeof(o.value) <> 'string'
                   or not (
                       p_options @> jsonb_build_array(o.value)
                   )
            ) then
                raise exception 'Invalid multi-select option'
                    using errcode = '22023';
            end if;

        when 'url' then

            if jsonb_typeof(p_value) <> 'string'
               or v_text !~* '^https?://[^[:space:]]+$'
            then
                raise exception 'Valid HTTP or HTTPS URL required'
                    using errcode = '22023';
            end if;

        when 'file' then

            if jsonb_typeof(p_value) <> 'string' then
                raise exception 'Attachment UUID required'
                    using errcode = '22023';
            end if;

            perform v_text::uuid;

    end case;
end;
$$;


-- =====================================================
-- Initialize custom field values
-- =====================================================

create function private.initialize_custom_field_values(
    p_project_id uuid,
    p_activity_id uuid,
    p_values jsonb,
    p_user_id uuid
)
returns void
language plpgsql
set search_path = ''
as $$
declare
    v_key text;
    v_value jsonb;
    v_definition public.custom_field_definitions%rowtype;
begin
    perform private.require_json_object(
        p_values,
        'Custom field values'
    );

    for v_key, v_value in
        select key, value
        from jsonb_each(p_values)
    loop

        select *
        into v_definition
        from public.custom_field_definitions d
        where d.project_id = p_project_id
          and d.field_key = v_key
          and d.is_active = true;

        if not found then
            raise exception
                'Unknown custom field: %', v_key
                using errcode = '22023';
        end if;

        if p_activity_id is null
           and v_definition.field_scope = 'activity'
        then
            raise exception
                'Field % is restricted to activities', v_key
                using errcode = '22023';
        end if;

        if p_activity_id is not null
           and v_definition.field_scope = 'project'
        then
            raise exception
                'Field % is restricted to projects', v_key
                using errcode = '22023';
        end if;

        perform private.validate_custom_field_input(
            v_definition.field_type,
            v_value,
            v_definition.options
        );

        if v_definition.field_type = 'file' then

            if not exists (
                select 1
                from public.attachments a
                where a.id = (v_value #>> '{}')::uuid
                  and a.project_id = p_project_id
                  and a.activity_id
                      is not distinct from p_activity_id
                  and a.is_deleted = false
            ) then
                raise exception
                    'Attachment does not belong to this record'
                    using errcode = '22023';
            end if;

        end if;

        insert into public.custom_field_values (
            project_id,
            activity_id,
            field_definition_id,
            field_value,
            created_by,
            updated_by
        )
        values (
            p_project_id,
            p_activity_id,
            v_definition.id,
            v_value,
            p_user_id,
            p_user_id
        );

    end loop;

    -- Verify required custom fields.

    for v_definition in
        select *
        from public.custom_field_definitions d
        where d.project_id = p_project_id
          and d.is_active = true
          and d.is_required = true
          and (
              d.field_scope = 'both'
              or (
                  p_activity_id is null
                  and d.field_scope = 'project'
              )
              or (
                  p_activity_id is not null
                  and d.field_scope = 'activity'
              )
          )
    loop

        if not (p_values ? v_definition.field_key) then
            raise exception
                'Required custom field missing: %',
                v_definition.field_label
                using errcode = '22023';
        end if;

        v_value := p_values -> v_definition.field_key;

        if v_value = 'null'::jsonb
           or v_value = '[]'::jsonb
           or (
               jsonb_typeof(v_value) = 'string'
               and btrim(v_value #>> '{}') = ''
           )
        then
            raise exception
                'Required custom field is empty: %',
                v_definition.field_label
                using errcode = '22023';
        end if;

    end loop;
end;
$$;


-- =====================================================
-- Public atomic project creation RPC
-- =====================================================

create function public.create_project(
    p_payload jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid;
    v_project_id uuid;
    v_project jsonb;

    v_status public.project_status;
    v_priority public.priority_level;

    v_planned_start date;
    v_planned_completion date;
    v_actual_start date;
    v_actual_completion date;
begin

    -- Authentication and authorization.

    v_user_id := private.require_pm_role();

    perform private.require_json_object(
        p_payload,
        'Project creation payload'
    );

    v_project := p_payload -> 'project';

    perform private.require_json_object(
        v_project,
        'Project'
    );

    -- Validate project status and priority.

    v_status := coalesce(
        v_project ->> 'status',
        'not_started'
    )::public.project_status;

    v_priority := coalesce(
        v_project ->> 'priority',
        'medium'
    )::public.priority_level;

    -- Completion must use the dedicated completion workflow.

    if v_status = 'completed' then
        raise exception
            'Create the project before using the project completion workflow'
            using errcode = '22023';
    end if;

    -- Validate planned dates.

    v_planned_start := private.parse_input_date(
        v_project ->> 'planned_start_date',
        'Project planned start date',
        true
    );

    v_planned_completion := private.parse_input_date(
        v_project ->> 'planned_completion_date',
        'Project planned completion date',
        true
    );

    if v_planned_completion < v_planned_start then
        raise exception
            'Planned completion cannot precede planned start'
            using errcode = '22023';
    end if;

    -- Validate actual dates.

    v_actual_start := private.parse_input_date(
        v_project ->> 'actual_start_date',
        'Project actual start date'
    );

    v_actual_completion := private.parse_input_date(
        v_project ->> 'actual_completion_date',
        'Project actual completion date'
    );

    perform private.validate_actual_dates(
        v_actual_start,
        v_actual_completion
    );

    perform private.set_audit_reason(
        'Initial project creation'
    );

    -- Create the main project.

    insert into public.projects (
        project_code,
        name,
        description,
        objectives,
        scope,
        department,
        category,
        project_manager_id,
        priority,
        status,
        planned_start_date,
        planned_completion_date,
        actual_start_date,
        actual_completion_date,
        remarks,
        created_by,
        updated_by
    )
    values (
        private.require_record_name(
            v_project ->> 'project_code'
        ),
        private.require_record_name(
            v_project ->> 'name'
        ),
        v_project ->> 'description',
        v_project ->> 'objectives',
        v_project ->> 'scope',
        v_project ->> 'department',
        v_project ->> 'category',
        v_user_id,
        v_priority,
        v_status,
        v_planned_start,
        v_planned_completion,
        v_actual_start,
        v_actual_completion,
        v_project ->> 'remarks',
        v_user_id,
        v_user_id
    )
    returning id into v_project_id;

    -- Serialize structural operations.

    perform private.lock_project_structure(
        v_project_id
    );

    -- Initialize team members.

    perform private.initialize_project_team(
        v_project_id,
        coalesce(
            p_payload -> 'team_members',
            '[]'::jsonb
        ),
        v_user_id
    );

    -- Initialize reminder settings.

    perform private.initialize_project_reminders(
        v_project_id,
        coalesce(
            p_payload -> 'reminder_settings',
            '{}'::jsonb
        ),
        v_user_id
    );

    -- Initialize custom field definitions.

    perform private.initialize_custom_field_definitions(
        v_project_id,
        coalesce(
            p_payload -> 'custom_field_definitions',
            '[]'::jsonb
        ),
        v_user_id
    );

    -- Initialize project-level custom field values.

    perform private.initialize_custom_field_values(
        v_project_id,
        null::uuid,
        coalesce(
            p_payload -> 'custom_fields',
            '{}'::jsonb
        ),
        v_user_id
    );

    -- Create all stages and nested sub-parts.

    perform private.insert_activity_tree(
        v_project_id,
        null::uuid,
        coalesce(
            p_payload -> 'activities',
            '[]'::jsonb
        ),
        v_user_id
    );

    -- Restore empty audit context.

    perform private.set_audit_reason(null);

    return v_project_id;

end;
$$;

-- =====================================================
-- Restrict execution permissions
-- =====================================================

revoke all on function
    private.require_json_object(jsonb, text)
    from public, anon, authenticated;

revoke all on function
    private.require_json_array(jsonb, text)
    from public, anon, authenticated;

revoke all on function
    private.parse_input_date(text, text, boolean)
    from public, anon, authenticated;

revoke all on function
    private.validate_assigned_user(uuid)
    from public, anon, authenticated;

revoke all on function
    private.insert_activity_tree(uuid, uuid, jsonb, uuid)
    from public, anon, authenticated;

revoke all on function
    private.initialize_project_team(uuid, jsonb, uuid)
    from public, anon, authenticated;

revoke all on function
    private.initialize_project_reminders(uuid, jsonb, uuid)
    from public, anon, authenticated;

revoke all on function
    private.initialize_custom_field_definitions(uuid, jsonb, uuid)
    from public, anon, authenticated;

revoke all on function
    private.validate_custom_field_input(
        public.custom_field_type, jsonb, jsonb
    )
    from public, anon, authenticated;

revoke all on function
    private.initialize_custom_field_values(
        uuid, uuid, jsonb, uuid
    )
    from public, anon, authenticated;

revoke all on function
    public.create_project(jsonb)
    from public, anon, authenticated;

-- Authenticated execution will be enabled during Phase 04G.
