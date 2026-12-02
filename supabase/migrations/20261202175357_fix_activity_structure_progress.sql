
create or replace function public.move_activity(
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

    v_source_becomes_leaf boolean := false;
    v_destination_becomes_parent boolean := false;

    v_old_parent_progress numeric;

    v_previous_reason text;

begin

    -- =============================================
    -- 1. Authorization and project mutation lock
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(p_project_id);

    perform private.require_editable_activity_structure(
        p_project_id
    );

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
    -- 2. Optimistic concurrency validation
    -- =============================================

    if p_expected_updated_at is null then

        raise exception
            'Expected activity update timestamp is required'
            using errcode = '22023';

    end if;

    if v_existing.updated_at
       is distinct from p_expected_updated_at then

        raise exception
            'Activity has been modified. Reload the project hierarchy'
            using errcode = '40001';

    end if;


    -- =============================================
    -- 3. Validate source and destination branches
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
    -- 4. Prevent self-parenting
    -- =============================================

    if p_new_parent_id = p_activity_id then

        raise exception
            'An activity cannot be its own parent'
            using errcode = '23514';

    end if;


    -- =============================================
    -- 5. Prevent recursive hierarchy cycles
    -- =============================================

    if not v_same_parent
       and p_new_parent_id is not null then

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
    -- 6. Retrieve current sibling ordering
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
    -- 7. Validate sibling concurrency snapshots
    -- =============================================

    if p_expected_source_order is null
       or p_expected_destination_order is null then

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
    -- 8. Calculate final sibling ordering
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

    if p_new_position is null
       or p_new_position < 0
       or p_new_position > v_destination_count then

        raise exception
            'Destination position must be between 0 and %',
            v_destination_count
            using errcode = '22023';

    end if;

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
    -- 9. Skip unnecessary structural updates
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
    -- 10. Detect structural progress transitions
    -- =============================================

    if not v_same_parent then

        -- Source parent loses its final child.

        if v_old_parent_id is not null then

            select not exists (

                select 1
                from public.activities a
                where a.project_id = p_project_id
                  and a.parent_id = v_old_parent_id
                  and a.id <> p_activity_id
                  and a.is_deleted = false

            )
            into v_source_becomes_leaf;

            if v_source_becomes_leaf then

                v_old_parent_progress :=
                    private.calculate_activity_progress(
                        p_project_id,
                        v_old_parent_id
                    );

            end if;

        end if;


        -- Destination receives its first child.

        if p_new_parent_id is not null then

            select not exists (

                select 1
                from public.activities a
                where a.project_id = p_project_id
                  and a.parent_id = p_new_parent_id
                  and a.is_deleted = false

            )
            into v_destination_becomes_parent;

        end if;

    end if;


    -- =============================================
    -- 11. Prepare Audit History context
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
    -- 12. Move activity to destination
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


        -- Normalize source sibling group.

        perform private.apply_activity_sibling_order(
            p_project_id,
            v_old_parent_id,
            v_new_source_order,
            v_user_id
        );

    end if;


    -- =============================================
    -- 13. Normalize destination sibling group
    -- =============================================

    perform private.apply_activity_sibling_order(
        p_project_id,
        p_new_parent_id,
        v_new_destination_order,
        v_user_id
    );


    -- =============================================
    -- 14. Parent-to-leaf progress retention
    -- =============================================

    if v_source_becomes_leaf then

        update public.activities

        set
            progress = private.validate_progress(
                v_old_parent_progress
            ),
            updated_by = v_user_id

        where id = v_old_parent_id
          and project_id = p_project_id
          and is_deleted = false
          and progress is distinct from
              v_old_parent_progress;

    end if;


    -- =============================================
    -- 15. Leaf-to-parent progress reset
    -- =============================================

    if v_destination_becomes_parent then

        update public.activities

        set
            progress = 0,
            updated_by = v_user_id

        where id = p_new_parent_id
          and project_id = p_project_id
          and is_deleted = false
          and progress <> 0;

    end if;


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
-- Restrict execution permissions
-- =====================================================

revoke all on function public.move_activity(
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
is 'Atomic activity moving and reordering with recursive hierarchy protection, cycle prevention, optimistic concurrency, immutable planned dates, structural progress transitions and automatic Audit History.';
