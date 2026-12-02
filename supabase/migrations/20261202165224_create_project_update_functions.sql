
-- =====================================================
-- Project editing: permitted field validation
-- =====================================================

create function private.validate_project_update_fields(
    p_changes jsonb
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
    v_key text;

    v_allowed_fields constant text[] := array[
        'project_code',
        'name',
        'description',
        'objectives',
        'scope',
        'department',
        'category',
        'priority',
        'status',
        'actual_start_date',
        'actual_completion_date',
        'remarks'
    ];

begin

    perform private.require_json_object(
        p_changes,
        'Project changes'
    );

    for v_key in
        select jsonb_object_keys(p_changes)
    loop

        -- Permanently protected planned dates.

        if v_key in (
            'planned_start_date',
            'planned_completion_date'
        ) then

            raise exception
                'Planned dates are permanently locked: %',
                v_key
                using errcode = '23514';

        end if;

        -- Reject protected or unsupported fields.

        if not (v_key = any(v_allowed_fields)) then

            raise exception
                'Project field cannot be edited: %',
                v_key
                using errcode = '22023';

        end if;

        -- Editable fields accept strings or null.
        -- Required fields are validated separately.

        if jsonb_typeof(p_changes -> v_key)
           not in ('string', 'null')
        then

            raise exception
                'Invalid value type for project field: %',
                v_key
                using errcode = '22023';

        end if;

    end loop;

end;
$$;



-- =====================================================
-- Project status transition validation
-- =====================================================

create function private.validate_project_status_transition(
    p_current_status public.project_status,
    p_new_status public.project_status
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin

    if p_new_status is null then

        raise exception
            'Project status is required'
            using errcode = '22023';

    end if;

    -- Completed projects cannot be reopened through
    -- the general project editing operation.

    if p_current_status = 'completed'
       and p_new_status <> 'completed'
    then

        raise exception
            'Completed project status cannot be changed through general editing'
            using errcode = '22023';

    end if;

    -- Completion must use the dedicated workflow.

    if p_current_status <> 'completed'
       and p_new_status = 'completed'
    then

        raise exception
            'Use the dedicated project completion operation'
            using errcode = '22023';

    end if;

end;
$$;



-- =====================================================
-- Atomic project update RPC
-- =====================================================

create function public.update_project(
    p_project_id uuid,
    p_changes jsonb,
    p_expected_updated_at timestamptz,
    p_reason text default null
)
returns public.projects
language plpgsql
security definer
set search_path = ''
as $$
declare

    v_user_id uuid;

    v_existing public.projects%rowtype;
    v_updated public.projects%rowtype;

    v_previous_reason text;

begin

    -- =============================================
    -- 1. Authorization and transaction locking
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    -- Lock the project row for the current transaction.

    select *
    into v_existing
    from public.projects
    where id = p_project_id
      and is_deleted = false
    for update;

    if not found then

        raise exception 'Active project not found'
            using errcode = 'P0002';

    end if;

    -- =============================================
    -- 2. Optimistic concurrency protection
    -- =============================================

    if p_expected_updated_at is null then

        raise exception
            'Expected project update timestamp is required'
            using errcode = '22023';

    end if;

    if v_existing.updated_at
       is distinct from p_expected_updated_at
    then

        raise exception
            'Project has been modified. Reload the latest project information before saving.'
            using errcode = '40001';

    end if;

    -- =============================================
    -- 3. Validate requested changes
    -- =============================================

    perform private.validate_project_update_fields(
        p_changes
    );

    -- Begin with the existing record.

    v_updated := v_existing;

    -- =============================================
    -- 4. Project code and name
    -- =============================================

    if p_changes ? 'project_code' then

        v_updated.project_code :=
            private.require_record_name(
                p_changes ->> 'project_code'
            );

    end if;

    if p_changes ? 'name' then

        v_updated.name :=
            private.require_record_name(
                p_changes ->> 'name'
            );

    end if;

    -- =============================================
    -- 5. General project information
    -- =============================================

    if p_changes ? 'description' then

        v_updated.description :=
            p_changes ->> 'description';

    end if;

    if p_changes ? 'objectives' then

        v_updated.objectives :=
            p_changes ->> 'objectives';

    end if;

    if p_changes ? 'scope' then

        v_updated.scope :=
            p_changes ->> 'scope';

    end if;

    if p_changes ? 'department' then

        v_updated.department :=
            p_changes ->> 'department';

    end if;

    if p_changes ? 'category' then

        v_updated.category :=
            p_changes ->> 'category';

    end if;

    if p_changes ? 'remarks' then

        v_updated.remarks :=
            p_changes ->> 'remarks';

    end if;

    -- =============================================
    -- 6. Project priority
    -- =============================================

    if p_changes ? 'priority' then

        v_updated.priority :=
            (p_changes ->> 'priority')
            ::public.priority_level;

        if v_updated.priority is null then

            raise exception
                'Project priority is required'
                using errcode = '22023';

        end if;

    end if;

    -- =============================================
    -- 7. Project status
    -- =============================================

    if p_changes ? 'status' then

        v_updated.status :=
            (p_changes ->> 'status')
            ::public.project_status;

    end if;

    perform private.validate_project_status_transition(
        v_existing.status,
        v_updated.status
    );

    -- =============================================
    -- 8. Actual dates
    -- =============================================

    if p_changes ? 'actual_start_date' then

        v_updated.actual_start_date :=
            private.parse_input_date(
                p_changes ->> 'actual_start_date',
                'Actual start date'
            );

    end if;

    if p_changes ? 'actual_completion_date' then

        v_updated.actual_completion_date :=
            private.parse_input_date(
                p_changes ->> 'actual_completion_date',
                'Actual completion date'
            );

    end if;

    perform private.validate_actual_dates(
        v_updated.actual_start_date,
        v_updated.actual_completion_date
    );

    if v_updated.status = 'completed'
       and v_updated.actual_completion_date is null
    then

        raise exception
            'Completed project requires an actual completion date'
            using errcode = '22023';

    end if;

    -- =============================================
    -- 9. Detect unchanged records
    -- =============================================

    if cardinality(
        private.get_changed_fields(
            to_jsonb(v_existing),
            to_jsonb(v_updated)
        )
    ) = 0
    then

        return v_existing;

    end if;

    -- =============================================
    -- 10. Prepare Audit History context
    -- =============================================

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(
        coalesce(
            nullif(btrim(p_reason), ''),
            'Project information updated'
        )
    );

    -- =============================================
    -- 11. Save editable project fields only
    -- =============================================

    update public.projects
    set
        project_code = v_updated.project_code,
        name = v_updated.name,
        description = v_updated.description,
        objectives = v_updated.objectives,
        scope = v_updated.scope,
        department = v_updated.department,
        category = v_updated.category,
        priority = v_updated.priority,
        status = v_updated.status,
        actual_start_date = v_updated.actual_start_date,
        actual_completion_date =
            v_updated.actual_completion_date,
        remarks = v_updated.remarks,
        updated_by = v_user_id

    where id = p_project_id
      and is_deleted = false

    returning *
    into v_updated;

    if not found then

        raise exception 'Project update failed'
            using errcode = 'P0002';

    end if;

    -- Existing database triggers automatically:
    -- 1. Update the record timestamp.
    -- 2. Protect planned dates.
    -- 3. Protect the original creator.
    -- 4. Generate Audit History.

    -- Restore the previous transaction audit context.

    perform private.set_audit_reason(
        v_previous_reason
    );

    return v_updated;

end;
$$;



-- =====================================================
-- Project editing execution permissions
-- =====================================================

revoke all on function
    private.validate_project_update_fields(jsonb)
    from public, anon, authenticated;

revoke all on function
    private.validate_project_status_transition(
        public.project_status,
        public.project_status
    )
    from public, anon, authenticated;

revoke all on function
    public.update_project(
        uuid,
        jsonb,
        timestamptz,
        text
    )
    from public, anon, authenticated;

-- Authenticated RPC execution will be enabled
-- during Phase 04G.

comment on function public.update_project(
    uuid,
    jsonb,
    timestamptz,
    text
)
is 'Authorized partial project update with immutable planned dates, optimistic concurrency protection and automatic Audit History.';
