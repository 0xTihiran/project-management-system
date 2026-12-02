
-- =====================================================
-- Validate activity update fields
-- =====================================================

create function private.validate_activity_update_fields(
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



-- =====================================================
-- Validate activity owner assignment
-- =====================================================

create function private.validate_activity_owner(
    p_project_id uuid,
    p_owner_id uuid
)
returns void
language plpgsql
stable
set search_path = ''
as $$
begin

    -- Activities may remain unassigned.

    if p_owner_id is null then
        return;
    end if;

    -- Owner must have an active user profile.

    perform private.validate_assigned_user(
        p_owner_id
    );

    -- Owner must belong to the project.

    if not exists (

        select 1
        from public.projects p

        where p.id = p_project_id
          and p.is_deleted = false

          and (

              p.project_manager_id = p_owner_id

              or exists (

                  select 1
                  from public.project_members m

                  where m.project_id = p.id
                    and m.user_id = p_owner_id
                    and m.is_active = true

              )

          )

    ) then

        raise exception
            'Activity owner must belong to the project'
            using errcode = '22023';

    end if;

end;
$$;



-- =====================================================
-- Validate activity update state
-- =====================================================

create function private.validate_activity_update_state(
    p_existing public.activities,
    p_updated public.activities,
    p_changes jsonb
)
returns public.activities
language plpgsql
set search_path = ''
as $$
declare

    v_result public.activities%rowtype;
    v_project public.projects%rowtype;

    v_has_children boolean;
    v_has_unfinished_descendants boolean;
    v_has_restricted_ancestor boolean;

begin

    v_result := p_updated;

    v_project :=
        private.require_active_project(
            p_existing.project_id
        );

    -- Prevent activity status or progress changes
    -- after the main project has been completed.

    if v_project.status = 'completed'

       and (

           v_result.status
               is distinct from p_existing.status

           or v_result.progress
               is distinct from p_existing.progress

       )

    then

        raise exception
            'Activity status and progress cannot be changed after project completion'
            using errcode = '22023';

    end if;

    -- Required activity fields.

    if v_result.status is null then

        raise exception
            'Activity status is required'
            using errcode = '22023';

    end if;

    if v_result.priority is null then

        raise exception
            'Activity priority is required'
            using errcode = '22023';

    end if;

    -- Validate actual completion date.

    perform private.validate_actual_dates(
        null::date,
        v_result.actual_completion_date
    );

    -- Validate owner only when explicitly submitted.

    if p_changes ? 'owner_id' then

        perform private.validate_activity_owner(
            v_result.project_id,
            v_result.owner_id
        );

    end if;

    -- Detect existing non-deleted children.

    select exists (

        select 1
        from public.activities a

        where a.project_id = p_existing.project_id
          and a.parent_id = p_existing.id
          and a.is_deleted = false

    )
    into v_has_children;

    -- Parent progress cannot be manually edited.

    if v_has_children
       and p_changes ? 'progress'
    then

        raise exception
            'Parent activity progress is calculated from descendants'
            using errcode = '22023';

    end if;

    -- Validate submitted or existing stored progress.

    v_result.progress :=
        private.validate_progress(
            v_result.progress
        );

    -- Check ancestor restrictions when changing
    -- activity status or progress.

    if v_result.status
           is distinct from p_existing.status

       or v_result.progress
           is distinct from p_existing.progress

    then

        with recursive ancestors as (

            select
                a.id,
                a.parent_id,
                a.status,
                a.is_deleted

            from public.activities a

            where a.id = p_existing.parent_id
              and a.project_id = p_existing.project_id

            union all

            select
                a.id,
                a.parent_id,
                a.status,
                a.is_deleted

            from public.activities a

            join ancestors x
                on a.id = x.parent_id

            where a.project_id = p_existing.project_id

        )

        select exists (

            select 1
            from ancestors

            where is_deleted = true
               or status in ('completed', 'cancelled')

        )
        into v_has_restricted_ancestor;

        if v_has_restricted_ancestor then

            raise exception
                'Activity status or progress cannot be changed beneath a completed, cancelled or deleted ancestor'
                using errcode = '22023';

        end if;

    end if;

    -- =============================================
    -- Completed activity validation
    -- =============================================

    if v_result.status = 'completed' then

        if v_result.actual_completion_date is null then

            raise exception
                'Completed activity requires an actual completion date'
                using errcode = '22023';

        end if;

        -- Validate all eligible descendants.
        -- Deleted and cancelled branches are excluded.

        if v_has_children then

            with recursive descendants as (

                select
                    a.id,
                    a.status

                from public.activities a

                where a.project_id = p_existing.project_id
                  and a.parent_id = p_existing.id
                  and a.is_deleted = false
                  and a.status <> 'cancelled'

                union all

                select
                    a.id,
                    a.status

                from public.activities a

                join descendants d
                    on a.parent_id = d.id

                where a.project_id = p_existing.project_id
                  and a.is_deleted = false
                  and a.status <> 'cancelled'

            )

            select exists (

                select 1
                from descendants
                where status <> 'completed'

            )
            into v_has_unfinished_descendants;

            if v_has_unfinished_descendants then

                raise exception
                    'Activity cannot be completed while eligible descendants remain unfinished'
                    using errcode = '22023';

            end if;

        end if;

        -- Completed activity stored progress is 100%.

        v_result.progress := 100;

    -- =============================================
    -- Reopening a completed activity
    -- =============================================

    elsif p_existing.status = 'completed' then

        -- Parent progress returns to calculated mode.

        if v_has_children then

            v_result.progress := 0;

        elsif not (p_changes ? 'progress') then

            -- Require an explicit new progress value
            -- when reopening a completed leaf.

            raise exception
                'Reopening a completed leaf activity requires an explicit progress value'
                using errcode = '22023';

        end if;

        -- Actual dates remain manually controlled.
        -- No automatic date clearing is performed.

    end if;

    return v_result;

end;
$$;


-- =====================================================
-- Authorized atomic activity editing
-- =====================================================

create function public.update_activity(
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


-- =====================================================
-- Activity editing execution permissions
-- =====================================================

revoke all on function
    private.validate_activity_update_fields(
        jsonb
    )
    from public, anon, authenticated;

revoke all on function
    private.validate_activity_owner(
        uuid,
        uuid
    )
    from public, anon, authenticated;

revoke all on function
    private.validate_activity_update_state(
        public.activities,
        public.activities,
        jsonb
    )
    from public, anon, authenticated;

revoke all on function
    public.update_activity(
        uuid,
        uuid,
        jsonb,
        timestamptz,
        text
    )
    from public, anon, authenticated;

-- Authenticated RPC execution will be granted
-- during Phase 04G.

comment on function public.update_activity(
    uuid,
    uuid,
    jsonb,
    timestamptz,
    text
)
is 'Authorized atomic activity editing with immutable planned dates, recursive hierarchy validation, optimistic concurrency and automatic Audit History.';

comment on function private.validate_activity_update_state(
    public.activities,
    public.activities,
    jsonb
)
is 'Validates activity status, actual dates, owner assignment, progress and ancestor or descendant restrictions.';
