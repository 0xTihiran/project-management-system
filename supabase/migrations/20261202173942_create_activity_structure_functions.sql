
-- =====================================================
-- Protect project structure
-- =====================================================

create function private.require_editable_activity_structure(
    p_project_id uuid
)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
    v_project public.projects%rowtype;
begin

    v_project :=
        private.require_active_project(p_project_id);

    if v_project.status in ('completed', 'cancelled') then

        raise exception
            'Activity structure cannot be modified in a completed or cancelled project'
            using errcode = '22023';

    end if;

end;
$$;


-- =====================================================
-- Validate structural branch
-- =====================================================

create function private.validate_activity_structure_branch(
    p_project_id uuid,
    p_parent_id uuid
)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
    v_restricted boolean;
begin

    -- NULL represents the project root.

    if p_parent_id is null then
        return;
    end if;

    perform private.require_active_activity(
        p_project_id,
        p_parent_id
    );

    with recursive ancestors as (

        select
            a.id,
            a.parent_id,
            a.status,
            a.is_deleted

        from public.activities a

        where a.id = p_parent_id
          and a.project_id = p_project_id

        union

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

    select exists (

        select 1
        from ancestors

        where is_deleted = true
           or status in ('completed', 'cancelled')

    )
    into v_restricted;

    if v_restricted then

        raise exception
            'Activity structure cannot be modified beneath a completed, cancelled or deleted activity'
            using errcode = '22023';

    end if;

end;
$$;



-- =====================================================
-- Retrieve active sibling ordering
-- =====================================================

create function private.get_activity_sibling_order(
    p_project_id uuid,
    p_parent_id uuid
)
returns uuid[]
language sql
stable
set search_path = ''
as $$

    select coalesce(

        array_agg(
            a.id
            order by a.sort_order, a.id
        ),

        array[]::uuid[]

    )

    from public.activities a

    where a.project_id = p_project_id

      and a.parent_id
          is not distinct from p_parent_id

      and a.is_deleted = false;

$$;


-- =====================================================
-- Apply validated sibling ordering
-- =====================================================

create function private.apply_activity_sibling_order(
    p_project_id uuid,
    p_parent_id uuid,
    p_ordered_ids uuid[],
    p_user_id uuid
)
returns void
language plpgsql
set search_path = ''
as $$
declare
    v_current_ids uuid[];
begin

    if p_ordered_ids is null then

        raise exception
            'Sibling ordering is required'
            using errcode = '22023';

    end if;

    v_current_ids :=
        private.get_activity_sibling_order(
            p_project_id,
            p_parent_id
        );

    -- Require every active sibling exactly once.

    if cardinality(p_ordered_ids)
           is distinct from cardinality(v_current_ids)

       or array_position(
           p_ordered_ids,
           null::uuid
       ) is not null

       or not (
           p_ordered_ids @> v_current_ids
           and p_ordered_ids <@ v_current_ids
       )

    then

        raise exception
            'Sibling ordering must contain every active sibling exactly once'
            using errcode = '22023';

    end if;

    -- Update only records whose position changed.

    update public.activities a

    set
        sort_order = (x.position - 1)::integer,
        updated_by = p_user_id

    from unnest(p_ordered_ids)
        with ordinality as x(activity_id, position)

    where a.id = x.activity_id
      and a.project_id = p_project_id

      and a.parent_id
          is not distinct from p_parent_id

      and a.is_deleted = false

      and a.sort_order
          is distinct from (x.position - 1)::integer;

end;
$$;



-- =====================================================
-- Atomic activity moving and reordering
-- =====================================================

create function public.move_activity(
    p_project_id uuid,
    p_activity_id uuid,
    p_new_parent_id uuid,
    p_new_position integer,
    p_expected_updated_at timestamptz,
    p_expected_source_order uuid[],
    p_expected_destination_order uuid[],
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
    v_result public.activities%rowtype;

    v_old_parent_id uuid;

    v_source_order uuid[];
    v_destination_order uuid[];

    v_new_source_order uuid[];
    v_new_destination_order uuid[];

    v_destination_count integer;

    v_same_parent boolean;
    v_cycle_detected boolean;

    v_previous_reason text;

begin

    -- =============================================
    -- 1. Authorization and project mutation lock
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    perform private.require_editable_activity_structure(
        p_project_id
    );

    -- =============================================
    -- 2. Retrieve and lock the activity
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

    v_old_parent_id := v_existing.parent_id;

    v_same_parent :=
        v_old_parent_id
        is not distinct from p_new_parent_id;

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
            'Activity has been modified. Reload the project hierarchy before saving'
            using errcode = '40001';

    end if;

    -- =============================================
    -- 4. Validate source and destination branches
    -- =============================================

    perform private.validate_activity_structure_branch(
        p_project_id,
        v_old_parent_id
    );

    perform private.validate_activity_structure_branch(
        p_project_id,
        p_new_parent_id
    );

    -- =============================================
    -- 5. Prevent self-parenting
    -- =============================================

    if p_new_parent_id = p_activity_id then

        raise exception
            'An activity cannot be its own parent'
            using errcode = '23514';

    end if;

    -- =============================================
    -- 6. Prevent recursive hierarchy cycles
    -- =============================================

    if not v_same_parent
       and p_new_parent_id is not null
    then

        with recursive descendants as (

            select a.id

            from public.activities a

            where a.project_id = p_project_id
              and a.parent_id = p_activity_id

            union

            select a.id

            from public.activities a

            join descendants d
                on a.parent_id = d.id

            where a.project_id = p_project_id

        )

        select exists (

            select 1
            from descendants

            where id = p_new_parent_id

        )
        into v_cycle_detected;

        if v_cycle_detected then

            raise exception
                'An activity cannot be moved beneath its own descendant'
                using errcode = '23514';

        end if;

    end if;

    -- =============================================
    -- 7. Retrieve current sibling ordering
    -- =============================================

    v_source_order :=
        private.get_activity_sibling_order(
            p_project_id,
            v_old_parent_id
        );

    v_destination_order :=
        private.get_activity_sibling_order(
            p_project_id,
            p_new_parent_id
        );

    -- =============================================
    -- 8. Validate sibling concurrency snapshots
    -- =============================================

    if p_expected_source_order is null

       or p_expected_destination_order is null

    then

        raise exception
            'Source and destination sibling snapshots are required'
            using errcode = '22023';

    end if;

    if v_source_order
           is distinct from p_expected_source_order

       or v_destination_order
           is distinct from p_expected_destination_order

    then

        raise exception
            'Activity hierarchy has changed. Reload the latest sibling ordering'
            using errcode = '40001';

    end if;

    -- =============================================
    -- 9. Remove the activity from its old position
    -- =============================================

    v_new_source_order :=
        array_remove(
            v_source_order,
            p_activity_id
        );

    if v_same_parent then

        v_new_destination_order :=
            v_new_source_order;

    else

        v_new_destination_order :=
            v_destination_order;

    end if;

    v_destination_count :=
        cardinality(v_new_destination_order);

    -- =============================================
    -- 10. Validate destination position
    -- =============================================

    if p_new_position is null

       or p_new_position < 0

       or p_new_position > v_destination_count

    then

        raise exception
            'Destination position must be between 0 and %',
            v_destination_count
            using errcode = '22023';

    end if;

    -- =============================================
    -- 11. Insert into the requested position
    -- =============================================

    v_new_destination_order :=

        coalesce(

            v_new_destination_order[
                1:p_new_position
            ],

            array[]::uuid[]

        )

        || array[p_activity_id]

        || coalesce(

            v_new_destination_order[
                (p_new_position + 1):v_destination_count
            ],

            array[]::uuid[]

        );

    -- =============================================
    -- 12. Detect unnecessary structural updates
    -- =============================================

    if v_same_parent

       and v_new_destination_order
           is not distinct from v_source_order

       and not exists (

           select 1

           from unnest(v_source_order)
               with ordinality as x(activity_id, position)

           join public.activities a
               on a.id = x.activity_id

           where a.sort_order
               is distinct from (x.position - 1)::integer

       )

    then

        return v_existing;

    end if;

    -- =============================================
    -- 13. Prepare Audit History context
    -- =============================================

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(

        coalesce(

            nullif(btrim(p_reason), ''),

            case
                when v_same_parent
                    then 'Activity reordered'
                else 'Activity moved'
            end

        )

    );

    -- =============================================
    -- 14. Change parent relationship when required
    -- =============================================

    if not v_same_parent then

        update public.activities

        set
            parent_id = p_new_parent_id,
            sort_order = p_new_position,
            updated_by = v_user_id

        where id = p_activity_id
          and project_id = p_project_id
          and is_deleted = false;

        -- Normalize the original sibling group.

        perform private.apply_activity_sibling_order(
            p_project_id,
            v_old_parent_id,
            v_new_source_order,
            v_user_id
        );

    end if;

    -- =============================================
    -- 15. Normalize destination sibling ordering
    -- =============================================

    perform private.apply_activity_sibling_order(
        p_project_id,
        p_new_parent_id,
        v_new_destination_order,
        v_user_id
    );

    -- =============================================
    -- 16. Restore previous audit context
    -- =============================================

    perform private.set_audit_reason(
        v_previous_reason
    );

    -- =============================================
    -- 17. Return latest activity record
    -- =============================================

    select a.*
    into strict v_result

    from public.activities a

    where a.id = p_activity_id
      and a.project_id = p_project_id
      and a.is_deleted = false;

    return v_result;

end;
$$;


-- =====================================================
-- Structural management execution permissions
-- =====================================================

revoke all on function
    private.require_editable_activity_structure(
        uuid
    )
    from public, anon, authenticated;

revoke all on function
    private.validate_activity_structure_branch(
        uuid,
        uuid
    )
    from public, anon, authenticated;

revoke all on function
    private.get_activity_sibling_order(
        uuid,
        uuid
    )
    from public, anon, authenticated;

revoke all on function
    private.apply_activity_sibling_order(
        uuid,
        uuid,
        uuid[],
        uuid
    )
    from public, anon, authenticated;

revoke all on function
    public.move_activity(
        uuid,
        uuid,
        uuid,
        integer,
        timestamptz,
        uuid[],
        uuid[],
        text
    )
    from public, anon, authenticated;


-- =====================================================
-- Function documentation
-- =====================================================

comment on function public.move_activity(
    uuid,
    uuid,
    uuid,
    integer,
    timestamptz,
    uuid[],
    uuid[],
    text
)
is 'Authorized atomic activity moving and reordering with recursive cycle prevention, sibling snapshot concurrency protection, immutable planned dates and automatic Audit History.';

comment on function private.get_activity_sibling_order(
    uuid,
    uuid
)
is 'Returns deterministic ordering of all non-deleted activities within a sibling group.';

comment on function private.apply_activity_sibling_order(
    uuid,
    uuid,
    uuid[],
    uuid
)
is 'Applies contiguous zero-based ordering to a validated active sibling group.';

-- Authenticated RPC execution will be granted
-- during Phase 04G.


