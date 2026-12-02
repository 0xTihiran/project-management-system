
-- =====================================================
-- Validate activity creation context
-- =====================================================

create function private.validate_activity_creation_context(
    p_project_id uuid,
    p_parent_id uuid
)
returns void
language plpgsql
set search_path = ''
as $$
declare

    v_project public.projects%rowtype;
    v_parent public.activities%rowtype;

begin

    v_project :=
        private.require_active_project(
            p_project_id
        );

    -- Prevent structural changes to completed projects.

    if v_project.status = 'completed' then

        raise exception
            'New activities cannot be added to a completed project'
            using errcode = '22023';

    end if;

    if p_parent_id is not null then

        -- Verify that the parent exists, belongs to
        -- this project and has not been deleted.

        v_parent :=
            private.require_active_activity(
                p_project_id,
                p_parent_id
            );

        -- Check the complete ancestor chain.

        if exists (

            with recursive ancestors as (

                select
                    a.id,
                    a.parent_id,
                    a.status,
                    a.is_deleted
                from public.activities a
                where a.id = p_parent_id
                  and a.project_id = p_project_id

                union all

                select
                    a.id,
                    a.parent_id,
                    a.status,
                    a.is_deleted
                from public.activities a
                join ancestors x
                    on a.id = x.parent_id
                where a.project_id = p_project_id

            )

            select 1
            from ancestors
            where is_deleted = true
               or status in ('completed', 'cancelled')

        ) then

            raise exception
                'Activities cannot be added beneath a completed, cancelled or deleted activity'
                using errcode = '22023';

        end if;

    end if;

end;
$$;



-- =====================================================
-- Calculate the next sibling sort order
-- =====================================================

create function private.get_next_activity_sort_order(
    p_project_id uuid,
    p_parent_id uuid
)
returns integer
language sql
stable
set search_path = ''
as $$
    select
        coalesce(max(a.sort_order), -1) + 1
    from public.activities a
    where a.project_id = p_project_id
      and a.parent_id is not distinct from p_parent_id
      and a.is_deleted = false;
$$;



-- =====================================================
-- Extend recursive activity insertion
-- =====================================================

create or replace function private.insert_activity_tree(
    p_project_id uuid,
    p_parent_id uuid,
    p_activities jsonb,
    p_user_id uuid
)
returns void
language plpgsql
set search_path = ''
as $function$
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

        -- =============================================
        -- 7. Initialize custom field values
        -- =============================================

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


-- =====================================================
-- Atomic activity and recursive sub-part creation
-- =====================================================

create function public.create_activities(
    p_project_id uuid,
    p_parent_id uuid,
    p_activities jsonb,
    p_reason text default null
)
returns uuid[]
language plpgsql
security definer
set search_path = ''
as $$
declare

    v_user_id uuid;

    v_start_sort_order integer;
    v_activity_count integer;

    v_created_ids uuid[];

    v_previous_reason text;

begin

    -- =============================================
    -- 1. Authentication and authorization
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    -- =============================================
    -- 2. Validate the activity payload
    -- =============================================

    perform private.require_json_array(
        p_activities,
        'Activities'
    );

    v_activity_count :=
        jsonb_array_length(p_activities);

    if v_activity_count = 0 then

        raise exception
            'At least one activity is required'
            using errcode = '22023';

    end if;

    -- =============================================
    -- 3. Validate the project and parent
    -- =============================================

    perform private.validate_activity_creation_context(
        p_project_id,
        p_parent_id
    );

    -- =============================================
    -- 4. Determine the initial sibling position
    -- =============================================

    v_start_sort_order :=
        private.get_next_activity_sort_order(
            p_project_id,
            p_parent_id
        );

    -- =============================================
    -- 5. Prepare the Audit History context
    -- =============================================

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(
        coalesce(
            nullif(btrim(p_reason), ''),
            'New project activities created'
        )
    );

    -- =============================================
    -- 6. Insert the complete recursive tree
    -- =============================================

    perform private.insert_activity_tree(
        p_project_id,
        p_parent_id,
        p_activities,
        v_user_id
    );

    -- =============================================
    -- 7. Retrieve newly created direct activities
    -- =============================================

    select array_agg(
        a.id
        order by a.sort_order, a.id
    )
    into v_created_ids

    from public.activities a

    where a.project_id = p_project_id

      and a.parent_id is not distinct from p_parent_id

      and a.is_deleted = false

      and a.sort_order >= v_start_sort_order

      and a.sort_order <
          v_start_sort_order + v_activity_count;

    -- Verify that every submitted root was created.

    if cardinality(v_created_ids)
       is distinct from v_activity_count
    then

        raise exception
            'Activity creation result count mismatch'
            using errcode = 'P0001';

    end if;

    -- =============================================
    -- 8. Restore the previous audit context
    -- =============================================

    perform private.set_audit_reason(
        v_previous_reason
    );

    -- Return direct activity IDs in insertion order.

    return v_created_ids;

end;
$$;


-- =====================================================
-- Activity creation execution permissions
-- =====================================================

revoke all on function
    private.validate_activity_creation_context(
        uuid,
        uuid
    )
    from public, anon, authenticated;

revoke all on function
    private.get_next_activity_sort_order(
        uuid,
        uuid
    )
    from public, anon, authenticated;

revoke all on function
    private.insert_activity_tree(
        uuid,
        uuid,
        jsonb,
        uuid
    )
    from public, anon, authenticated;

revoke all on function
    public.create_activities(
        uuid,
        uuid,
        jsonb,
        text
    )
    from public, anon, authenticated;

-- Authenticated RPC access will be granted
-- during Phase 04G.

comment on function public.create_activities(
    uuid,
    uuid,
    jsonb,
    text
)
is 'Authorized atomic activity and recursive sub-part creation with immutable planned dates, sibling ordering and automatic Audit History.';

comment on function private.insert_activity_tree(
    uuid,
    uuid,
    jsonb,
    uuid
)
is 'Recursively inserts activity trees while preserving existing sibling positions and validating project hierarchy, dates, progress, owners and custom fields.';
