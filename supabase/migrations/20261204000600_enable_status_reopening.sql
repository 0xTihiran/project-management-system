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
               or status = 'cancelled'

        )
        into v_has_restricted_ancestor;

        if v_has_restricted_ancestor then

            raise exception
                'Activity status or progress cannot be changed beneath a cancelled or deleted ancestor'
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

    if v_result.status = 'not_started' then v_result.progress := 0; end if;
    return v_result;

end;
$$;

CREATE OR REPLACE FUNCTION "private"."validate_project_status_transition"("p_current_status" "public"."project_status", "p_new_status" "public"."project_status") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
begin

    if p_new_status is null then

        raise exception
            'Project status is required'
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

CREATE OR REPLACE FUNCTION "private"."protect_completed_project_status"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$

begin

    if old.status = 'completed'

       and new.status <> 'completed'
       and not (coalesce(current_setting('pms.reopen_project', true), '') = old.id::text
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

CREATE OR REPLACE FUNCTION "public"."update_project"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text" DEFAULT NULL::"text") RETURNS "public"."projects"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_existing public.projects%rowtype;
    v_updated public.projects%rowtype;

    v_previous_reason text;
    v_previous_reopen text;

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

    v_previous_reopen := current_setting('pms.reopen_project', true);
    perform set_config('pms.reopen_project', p_project_id::text, true);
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

    perform set_config('pms.reopen_project', coalesce(v_previous_reopen, ''), true);
    -- Restore the previous transaction audit context.

    perform private.set_audit_reason(
        v_previous_reason
    );

    return v_updated;

end;
$$;

CREATE OR REPLACE FUNCTION "private"."rollup_activity_completion"("p_project_id" "uuid", p_skip_activity uuid) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
DECLARE
  actor uuid;
  node record;
  total bigint;
  finished bigint;
  started bigint;
  latest date;
  next_status public.activity_status;
  next_date date;
  next_progress numeric;
  project_row public.projects;
BEGIN
  actor := private.begin_project_mutation(p_project_id);
  SELECT * INTO project_row FROM public.projects WHERE id=p_project_id;
  IF project_row.status IN ('cancelled','completed') THEN RETURN; END IF;
  FOR node IN
    WITH RECURSIVE tree AS (
      SELECT a.id, 0 AS depth FROM private.get_eligible_activities(p_project_id) a WHERE a.parent_id IS NULL
      UNION ALL
      SELECT a.id, t.depth+1 FROM private.get_eligible_activities(p_project_id) a JOIN tree t ON a.parent_id=t.id
    ) SELECT t.id FROM tree t ORDER BY t.depth DESC
  LOOP
    IF node.id = p_skip_activity THEN CONTINUE; END IF;
    SELECT count(*), count(*) FILTER (WHERE status='completed'),
      count(*) FILTER (WHERE status<>'not_started' OR progress>0), max(actual_completion_date)
    INTO total,finished,started,latest
    FROM public.activities WHERE project_id=p_project_id AND parent_id=node.id AND NOT is_deleted AND status<>'cancelled';
    IF total=0 THEN CONTINUE; END IF;
    next_status := CASE WHEN total=finished THEN 'completed'::public.activity_status WHEN started=0 THEN 'not_started'::public.activity_status ELSE 'in_progress'::public.activity_status END;
    next_date := CASE WHEN total=finished THEN latest ELSE NULL END;
    next_progress := CASE WHEN total=finished THEN 100 ELSE 0 END;
    UPDATE public.activities SET status=next_status,progress=next_progress,updated_by=actor
    WHERE id=node.id AND (status,progress) IS DISTINCT FROM (next_status,next_progress);
  END LOOP;
  SELECT count(*), count(*) FILTER (WHERE status='completed'), max(actual_completion_date)
  INTO total,finished,latest FROM private.get_eligible_activities(p_project_id);
  IF total>0 AND total=finished THEN
    UPDATE public.projects SET status='completed',updated_by=actor WHERE id=p_project_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION private.rollup_activity_completion(uuid,uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.rollup_activity_completion(p_project_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$ BEGIN PERFORM private.rollup_activity_completion(p_project_id, NULL::uuid); END; $$;

CREATE OR REPLACE FUNCTION "public"."update_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text" DEFAULT NULL::"text") RETURNS "public"."activities"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_existing public.activities%rowtype;
    v_updated public.activities%rowtype;

    v_previous_reason text;
    v_previous_reopen text;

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

    if p_changes ? 'responsible' then
        v_updated.responsible := private.normalize_responsible(p_changes -> 'responsible');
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

    if v_updated.status is distinct from v_existing.status or v_updated.progress is distinct from v_existing.progress then
        v_previous_reopen := current_setting('pms.reopen_project', true);
        perform set_config('pms.reopen_project', p_project_id::text, true);
        update public.projects set status='in_progress', updated_by=v_user_id
        where id=p_project_id and status='completed';
        perform set_config('pms.reopen_project', coalesce(v_previous_reopen,''), true);
    end if;
    update public.activities

    set

        name = v_updated.name,

        description = v_updated.description,

        owner_id = v_updated.owner_id,
        responsible = v_updated.responsible,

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

    perform private.rollup_activity_completion(p_project_id, case when p_changes ? 'status' then p_activity_id else null end);

    perform private.set_audit_reason(
        v_previous_reason
    );

    -- Return the latest complete activity record.

    select * into strict v_updated from public.activities where id=p_activity_id;
    return v_updated;

end;
$$;
COMMIT;
