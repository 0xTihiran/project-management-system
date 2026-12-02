
-- =====================================================
-- Retain the existing structural implementation
-- as a private internal function.
-- =====================================================

alter function public.move_activity(
    uuid, uuid, uuid, integer,
    timestamptz, uuid[], uuid[], text
)
set schema private;

alter function private.move_activity(
    uuid, uuid, uuid, integer,
    timestamptz, uuid[], uuid[], text
)
rename to move_activity_internal;

revoke all on function private.move_activity_internal(
    uuid, uuid, uuid, integer,
    timestamptz, uuid[], uuid[], text
)
from public, anon, authenticated;


-- =====================================================
-- Structural management with progress transitions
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
    v_old_parent_progress numeric;

    v_source_becomes_leaf boolean := false;
    v_destination_becomes_parent boolean := false;

    v_previous_reason text;
    v_reason text;

begin

    -- Authorize before accessing project information.
    -- The existing internal function will also authorize.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    perform private.require_editable_activity_structure(
        p_project_id
    );

    v_existing :=
        private.require_active_activity(
            p_project_id,
            p_activity_id
        );

    v_old_parent_id := v_existing.parent_id;

    -- Progress transitions occur only when
    -- the parent relationship actually changes.

    if v_old_parent_id
       is distinct from p_new_parent_id
    then

        perform private.validate_activity_structure_branch(
            p_project_id,
            v_old_parent_id
        );

        perform private.validate_activity_structure_branch(
            p_project_id,
            p_new_parent_id
        );

        -- Determine whether the source parent
        -- will lose its final non-deleted child.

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

        -- Determine whether the destination
        -- will receive its first active child.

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

    -- Execute the previously tested structural operation.
    -- This validates timestamps, sibling snapshots,
    -- positions, authorization and hierarchy cycles.

    v_result :=
        private.move_activity_internal(
            p_project_id,
            p_activity_id,
            p_new_parent_id,
            p_new_position,
            p_expected_updated_at,
            p_expected_source_order,
            p_expected_destination_order,
            p_reason
        );

    -- No additional updates for ordinary reordering.

    if v_old_parent_id
       is not distinct from p_new_parent_id
    then
        return v_result;
    end if;

    v_previous_reason :=
        private.get_audit_reason();

    v_reason := coalesce(
        nullif(btrim(p_reason), ''),
        'Activity moved'
    );

    perform private.set_audit_reason(v_reason);

    -- Parent-to-leaf:
    -- retain the previous effective progress.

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

    -- Leaf-to-parent:
    -- descendants now determine effective progress.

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

    perform private.set_audit_reason(
        v_previous_reason
    );

    return v_result;

end;
$$;


-- =====================================================
-- Execution restrictions
-- =====================================================

revoke all on function public.move_activity(
    uuid, uuid, uuid, integer,
    timestamptz, uuid[], uuid[], text
)
from public, anon, authenticated;

comment on function public.move_activity(
    uuid, uuid, uuid, integer,
    timestamptz, uuid[], uuid[], text
)
is 'Atomic activity moving and reordering with recursive hierarchy protection, sibling concurrency validation, immutable baselines and structural progress transitions.';


