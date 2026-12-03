BEGIN;
CREATE OR REPLACE FUNCTION "private"."validate_activity_update_state"("p_existing" "public"."activities", "p_updated" "public"."activities", "p_changes" "jsonb") RETURNS "public"."activities"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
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
CREATE OR REPLACE FUNCTION "public"."update_project"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text" DEFAULT NULL::"text") RETURNS "public"."projects"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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
COMMIT;
