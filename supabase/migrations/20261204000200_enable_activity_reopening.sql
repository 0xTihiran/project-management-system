CREATE OR REPLACE FUNCTION "private"."validate_activity_creation_context"("p_project_id" "uuid", "p_parent_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects%rowtype;
    v_parent public.activities%rowtype;

begin

    v_project :=
        private.require_active_project(
            p_project_id
        );

    -- Prevent structural changes to cancelled projects.

    if v_project.status = 'cancelled' then

        raise exception
            'New activities cannot be added to a cancelled project'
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
               or status = 'cancelled'

        ) then

            raise exception
                'Activities cannot be added beneath a cancelled or deleted activity'
                using errcode = '22023';

        end if;

    end if;

end;
$$;

CREATE OR REPLACE FUNCTION "private"."protect_completed_project_status"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$

begin

    if old.status = 'completed'

       and new.status <> 'completed'
       and not (new.status = 'in_progress' and new.actual_completion_date is null
         and coalesce(current_setting('pms.reopen_project', true), '') = old.id::text
         and private.can_manage_project(old.id))

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects cannot be reopened';

    end if;

    return new;

end;
$$;

CREATE OR REPLACE FUNCTION "public"."create_activities"("p_project_id" "uuid", "p_parent_id" "uuid", "p_activities" "jsonb", "p_reason" "text" DEFAULT NULL::"text") RETURNS "uuid"[]
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_start_sort_order integer;
    v_activity_count integer;

    v_created_ids uuid[];

    v_previous_reason text;
    v_previous_reopen text;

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

    -- Reopen within the same authorized, serialized transaction.
    v_previous_reopen := current_setting('pms.reopen_project', true);
    perform set_config('pms.reopen_project', p_project_id::text, true);
    update public.projects set status = 'in_progress',
        actual_completion_date = null, updated_by = v_user_id
    where id = p_project_id and status = 'completed';
    perform set_config('pms.reopen_project', coalesce(v_previous_reopen, ''), true);

    with recursive ancestors as (
        select id, parent_id from public.activities
        where id = p_parent_id and project_id = p_project_id
        union all
        select a.id, a.parent_id from public.activities a
        join ancestors x on a.id = x.parent_id
        where a.project_id = p_project_id
    )
    update public.activities a set status = 'in_progress', progress = 0,
        actual_completion_date = null, updated_by = v_user_id
    where a.project_id = p_project_id and a.id in (select id from ancestors)
      and a.status = 'completed';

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
