-- =====================================================
-- Retrieve activity subtree
-- =====================================================

create function private.get_activity_subtree_ids(
    p_project_id uuid,
    p_activity_id uuid
)
returns uuid[]
language sql
stable
set search_path = ''
as $$

    with recursive subtree as (

        select a.id

        from public.activities a

        where a.project_id = p_project_id
          and a.id = p_activity_id

        union

        select a.id

        from public.activities a

        join subtree s
            on a.parent_id = s.id

        where a.project_id = p_project_id

    )

    select coalesce(
        array_agg(s.id order by s.id),
        array[]::uuid[]
    )

    from subtree s;

$$;

-- =====================================================
-- Deactivate affected activity dependencies
-- =====================================================

create function private.deactivate_activity_dependencies(
    p_project_id uuid,
    p_activity_ids uuid[],
    p_user_id uuid
)
returns integer
language plpgsql
set search_path = ''
as $$
declare

    v_count integer;

begin

    update public.activity_dependencies d

    set
        is_active = false,
        removed_at = clock_timestamp(),
        removed_by = p_user_id,
        updated_by = p_user_id

    where d.project_id = p_project_id
      and d.is_active = true

      and (
          d.predecessor_id = any(p_activity_ids)
          or d.successor_id = any(p_activity_ids)
      );

    get diagnostics v_count = row_count;

    return v_count;

end;
$$;

-- =====================================================
-- Shared cascading activity soft deletion
-- =====================================================

create function private.soft_delete_activity_records(
    p_project_id uuid,
    p_activity_ids uuid[],
    p_user_id uuid,
    p_reason text
)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare

    v_activity_count integer := 0;
    v_attachment_count integer := 0;
    v_dependency_count integer := 0;

    v_reason text;

begin

    v_reason :=
        private.require_deletion_reason(p_reason);

    if p_activity_ids is null then

        raise exception
            'Activity deletion identifiers are required'
            using errcode = '22023';

    end if;


    -- =============================================
    -- 1. Deactivate affected dependencies
    -- =============================================

    v_dependency_count :=
        private.deactivate_activity_dependencies(
            p_project_id,
            p_activity_ids,
            p_user_id
        );


    -- =============================================
    -- 2. Soft-delete associated attachments
    -- =============================================

    update public.attachments a

    set
        is_deleted = true,
        deleted_at = clock_timestamp(),
        deleted_by = p_user_id,
        deletion_reason = v_reason

    where a.project_id = p_project_id
      and a.activity_id = any(p_activity_ids)
      and a.is_deleted = false;

    get diagnostics v_attachment_count = row_count;


    -- =============================================
    -- 3. Soft-delete activities
    -- =============================================

    update public.activities a

    set
        is_deleted = true,
        deleted_at = clock_timestamp(),
        deleted_by = p_user_id,
        deletion_reason = v_reason,
        updated_by = p_user_id

    where a.project_id = p_project_id
      and a.id = any(p_activity_ids)
      and a.is_deleted = false;

    get diagnostics v_activity_count = row_count;


    -- =============================================
    -- 4. Return deletion summary
    -- =============================================

    return jsonb_build_object(

        'activities_deleted',
            v_activity_count,

        'attachments_deleted',
            v_attachment_count,

        'dependencies_deactivated',
            v_dependency_count

    );

end;
$$;


-- =====================================================
-- Authorized recursive activity deletion
-- =====================================================

create function public.delete_activity(
    p_project_id uuid,
    p_activity_id uuid,
    p_expected_updated_at timestamptz,
    p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare

    v_user_id uuid;

    v_existing public.activities%rowtype;

    v_parent_id uuid;
    v_activity_ids uuid[];

    v_parent_becomes_leaf boolean := false;
    v_previous_parent_progress numeric;

    v_remaining_siblings uuid[];

    v_reason text;
    v_previous_reason text;

    v_result jsonb;

begin

    -- =============================================
    -- 1. Authorization and project locking
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    perform private.require_editable_activity_structure(
        p_project_id
    );

    v_reason :=
        private.require_deletion_reason(
            p_reason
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


    -- =============================================
    -- 3. Optimistic concurrency
    -- =============================================

    if p_expected_updated_at is null then

        raise exception
            'Expected activity update timestamp is required'
            using errcode = '22023';

    end if;

    if v_existing.updated_at
       is distinct from p_expected_updated_at then

        raise exception
            'Activity has been modified. Reload before deleting'
            using errcode = '40001';

    end if;


    -- =============================================
    -- 4. Validate the source branch
    -- =============================================

    v_parent_id := v_existing.parent_id;

    perform private.validate_activity_structure_branch(
        p_project_id,
        v_parent_id
    );


    -- =============================================
    -- 5. Retrieve the entire subtree
    -- =============================================

    v_activity_ids :=
        private.get_activity_subtree_ids(
            p_project_id,
            p_activity_id
        );

    if cardinality(v_activity_ids) = 0 then

        raise exception
            'Activity subtree could not be located'
            using errcode = '22023';

    end if;


    -- =============================================
    -- 6. Detect parent-to-leaf transition
    -- =============================================

    if v_parent_id is not null then

        select not exists (

            select 1

            from public.activities a

            where a.project_id = p_project_id
              and a.parent_id = v_parent_id
              and a.is_deleted = false

              and not (
                  a.id = any(v_activity_ids)
              )

        )
        into v_parent_becomes_leaf;

        if v_parent_becomes_leaf then

            v_previous_parent_progress :=
                private.calculate_activity_progress(
                    p_project_id,
                    v_parent_id
                );

        end if;

    end if;


    -- =============================================
    -- 7. Set Audit History context
    -- =============================================

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(
        v_reason
    );


    -- =============================================
    -- 8. Execute cascading soft deletion
    -- =============================================

    v_result :=
        private.soft_delete_activity_records(
            p_project_id,
            v_activity_ids,
            v_user_id,
            v_reason
        );


    -- =============================================
    -- 9. Normalize surviving sibling ordering
    -- =============================================

    v_remaining_siblings :=
        private.get_activity_sibling_order(
            p_project_id,
            v_parent_id
        );

    perform private.apply_activity_sibling_order(
        p_project_id,
        v_parent_id,
        v_remaining_siblings,
        v_user_id
    );


    -- =============================================
    -- 10. Retain progress when parent becomes leaf
    -- =============================================

    if v_parent_becomes_leaf then

        update public.activities

        set
            progress = private.validate_progress(
                v_previous_parent_progress
            ),

            updated_by = v_user_id

        where id = v_parent_id
          and project_id = p_project_id
          and is_deleted = false

          and progress is distinct from
              v_previous_parent_progress;

    end if;


    -- =============================================
    -- 11. Restore previous audit context
    -- =============================================

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- =============================================
    -- 12. Return deletion summary
    -- =============================================

    return v_result || jsonb_build_object(

        'project_id',
            p_project_id,

        'activity_id',
            p_activity_id,

        'deletion_reason',
            v_reason,

        'project_progress',
            private.calculate_project_progress(
                p_project_id
            ),

        'parent_became_leaf',
            v_parent_becomes_leaf

    );

end;
$$;


-- =====================================================
-- Authorized cascading project deletion
-- =====================================================

create function public.delete_project(
    p_project_id uuid,
    p_expected_updated_at timestamptz,
    p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare

    v_user_id uuid;

    v_existing public.projects%rowtype;

    v_activity_ids uuid[];

    v_reason text;
    v_previous_reason text;

    v_result jsonb;

    v_general_attachment_count integer := 0;
    v_remaining_dependency_count integer := 0;
    v_team_count integer := 0;
    v_reminder_count integer := 0;

begin

    -- =============================================
    -- 1. Authorization and project mutation lock
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    v_reason :=
        private.require_deletion_reason(
            p_reason
        );


    -- =============================================
    -- 2. Retrieve and lock the project
    -- =============================================

    select p.*
    into strict v_existing

    from public.projects p

    where p.id = p_project_id
      and p.is_deleted = false

    for update;


    -- =============================================
    -- 3. Optimistic concurrency validation
    -- =============================================

    if p_expected_updated_at is null then

        raise exception
            'Expected project update timestamp is required'
            using errcode = '22023';

    end if;

    if v_existing.updated_at
       is distinct from p_expected_updated_at then

        raise exception
            'Project has been modified. Reload before deleting'
            using errcode = '40001';

    end if;


    -- =============================================
    -- 4. Retrieve all project activity identifiers
    -- =============================================

    select coalesce(

        array_agg(a.id order by a.id),

        array[]::uuid[]

    )
    into v_activity_ids

    from public.activities a

    where a.project_id = p_project_id;


    -- =============================================
    -- 5. Prepare Audit History context
    -- =============================================

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(
        v_reason
    );


    -- =============================================
    -- 6. Soft-delete all project activities
    -- =============================================

    v_result :=
        private.soft_delete_activity_records(
            p_project_id,
            v_activity_ids,
            v_user_id,
            v_reason
        );


    -- =============================================
    -- 7. Deactivate any remaining dependencies
    -- =============================================

    update public.activity_dependencies

    set
        is_active = false,
        removed_at = clock_timestamp(),
        removed_by = v_user_id,
        updated_by = v_user_id

    where project_id = p_project_id
      and is_active = true;

    get diagnostics
        v_remaining_dependency_count = row_count;


    -- =============================================
    -- 8. Soft-delete remaining project attachments
    -- =============================================

    update public.attachments

    set
        is_deleted = true,
        deleted_at = clock_timestamp(),
        deleted_by = v_user_id,
        deletion_reason = v_reason

    where project_id = p_project_id
      and is_deleted = false;

    get diagnostics
        v_general_attachment_count = row_count;


    -- =============================================
    -- 9. Deactivate project team assignments
    -- =============================================

    update public.project_members

    set
        is_active = false,
        removed_at = clock_timestamp(),
        removed_by = v_user_id

    where project_id = p_project_id
      and is_active = true;

    get diagnostics v_team_count = row_count;


    -- =============================================
    -- 10. Disable deadline reminders
    -- =============================================

    update public.project_reminder_settings

    set
        is_enabled = false,
        updated_by = v_user_id

    where project_id = p_project_id
      and is_enabled = true;

    get diagnostics v_reminder_count = row_count;


    -- =============================================
    -- 11. Soft-delete the project itself
    -- =============================================

    update public.projects

    set
        is_deleted = true,
        deleted_at = clock_timestamp(),
        deleted_by = v_user_id,
        deletion_reason = v_reason,
        updated_by = v_user_id

    where id = p_project_id
      and is_deleted = false;


    -- =============================================
    -- 12. Restore previous audit context
    -- =============================================

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- =============================================
    -- 13. Return complete deletion summary
    -- =============================================

    return jsonb_build_object(

        'project_id',
            p_project_id,

        'project_deleted',
            true,

        'activities_deleted',
            (v_result ->> 'activities_deleted')::integer,

        'attachments_deleted',
            (v_result ->> 'attachments_deleted')::integer
            + v_general_attachment_count,

        'dependencies_deactivated',
            (v_result ->> 'dependencies_deactivated')::integer
            + v_remaining_dependency_count,

        'team_members_deactivated',
            v_team_count,

        'reminders_disabled',
            v_reminder_count,

        'deletion_reason',
            v_reason

    );

end;
$$;

-- =====================================================
-- Restrict deletion function execution
-- =====================================================

revoke all on function
    private.get_activity_subtree_ids(
        uuid, uuid
    )
from public, anon, authenticated;


revoke all on function
    private.deactivate_activity_dependencies(
        uuid, uuid[], uuid
    )
from public, anon, authenticated;


revoke all on function
    private.soft_delete_activity_records(
        uuid, uuid[], uuid, text
    )
from public, anon, authenticated;


revoke all on function
    public.delete_activity(
        uuid, uuid, timestamptz, text
    )
from public, anon, authenticated;


revoke all on function
    public.delete_project(
        uuid, timestamptz, text
    )
from public, anon, authenticated;


-- =====================================================
-- Function documentation
-- =====================================================

comment on function public.delete_activity(
    uuid, uuid, timestamptz, text
)
is 'Authorized cascading activity soft deletion with mandatory reason, recursive hierarchy preservation, immutable baselines, dependency deactivation and permanent Audit History.';


comment on function public.delete_project(
    uuid, timestamptz, text
)
is 'Authorized atomic project soft deletion with cascading activity and attachment deletion, team and dependency deactivation, reminder disabling and permanent Audit History.';


comment on function private.get_activity_subtree_ids(
    uuid, uuid
)
is 'Returns the complete recursive activity subtree including historical deleted descendants.';


-- Authenticated execution will be granted
-- during Phase 04G.

