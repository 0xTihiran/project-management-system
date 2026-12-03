-- Local candidate: operational completion, formal reporting checks retained.
BEGIN;
CREATE OR REPLACE FUNCTION "private"."validate_formal_completion_integrity"("p_project_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;
    v_closure public.project_closure_details;

    v_eligible_count bigint;
    v_incomplete_count bigint;
    v_latest_actual_date date;

begin

    if p_project_id is null then
        return;
    end if;


    select p.*
    into v_project
    from public.projects p
    where p.id = p_project_id;


    -- Deleted and noncompleted projects do not
    -- require completed-project integrity validation.

    if not found then
        return;
    end if;

    if v_project.is_deleted
       or v_project.status <> 'completed'
    then
        return;
    end if;


    -- Actual project completion date is mandatory.

    if v_project.actual_completion_date is null then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require an actual completion date';

    end if;


    perform private.validate_actual_dates(

        v_project.actual_start_date,

        v_project.actual_completion_date

    );


    -- Verify closure record.

    select c.*
    into v_closure
    from public.project_closure_details c
    where c.project_id = p_project_id;


    if not found then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require a closure record';

    end if;


    if nullif(
        btrim(v_closure.executive_summary),
        ''
    ) is null then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require an executive summary';

    end if;


    -- Validate all eligible activities.

    select

        count(*),

        count(*) filter (

            where a.status <> 'completed'

               or a.actual_completion_date is null

               or a.progress <> 100

               or a.actual_completion_date >
                    private.application_today()

        ),

        max(a.actual_completion_date)

    into

        v_eligible_count,

        v_incomplete_count,

        v_latest_actual_date

    from private.get_eligible_activities(
        p_project_id
    ) e

    join public.activities a
        on a.id = e.id;


    if v_eligible_count = 0 then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require eligible activities';

    end if;


    if v_incomplete_count > 0 then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects cannot contain incomplete eligible activities';

    end if;


    -- Project completion cannot precede
    -- the latest eligible activity completion.

    if v_latest_actual_date is not null

       and v_project.actual_completion_date
           < v_latest_actual_date

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Project completion cannot precede eligible activity completion';

    end if;


    -- Required custom fields must remain valid.

    perform private.enforce_project_required_custom_fields(
        p_project_id
    );

end;
$$;

REVOKE ALL ON FUNCTION private.validate_formal_completion_integrity(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION "private"."validate_completed_project_integrity"("p_project_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;
    v_closure public.project_closure_details;

    v_eligible_count bigint;
    v_incomplete_count bigint;
    v_latest_actual_date date;

begin

    if p_project_id is null then
        return;
    end if;


    select p.*
    into v_project
    from public.projects p
    where p.id = p_project_id;


    -- Deleted and noncompleted projects do not
    -- require completed-project integrity validation.

    if not found then
        return;
    end if;

    if v_project.is_deleted
       or v_project.status <> 'completed'
    then
        return;
    end if;


    -- Actual project completion date is mandatory.

    if v_project.actual_completion_date is null then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require an actual completion date';

    end if;


    perform private.validate_actual_dates(

        v_project.actual_start_date,

        v_project.actual_completion_date

    );


    -- Validate all eligible activities.

    select

        count(*),

        count(*) filter (

            where a.status <> 'completed'

               or a.actual_completion_date is null

               or a.progress <> 100

               or a.actual_completion_date >
                    private.application_today()

        ),

        max(a.actual_completion_date)

    into

        v_eligible_count,

        v_incomplete_count,

        v_latest_actual_date

    from private.get_eligible_activities(
        p_project_id
    ) e

    join public.activities a
        on a.id = e.id;


    if v_eligible_count = 0 then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require eligible activities';

    end if;


    if v_incomplete_count > 0 then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects cannot contain incomplete eligible activities';

    end if;


    -- Project completion cannot precede
    -- the latest eligible activity completion.

    if v_latest_actual_date is not null

       and v_project.actual_completion_date
           < v_latest_actual_date

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Project completion cannot precede eligible activity completion';

    end if;


    -- Required custom fields must remain valid.



end;
$$;

CREATE OR REPLACE FUNCTION private.rollup_activity_completion(p_project_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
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
    SELECT count(*), count(*) FILTER (WHERE status='completed'),
      count(*) FILTER (WHERE status<>'not_started' OR progress>0), max(actual_completion_date)
    INTO total,finished,started,latest
    FROM public.activities WHERE project_id=p_project_id AND parent_id=node.id AND NOT is_deleted AND status<>'cancelled';
    IF total=0 THEN CONTINUE; END IF;
    next_status := CASE WHEN total=finished THEN 'completed'::public.activity_status WHEN started=0 THEN 'not_started'::public.activity_status ELSE 'in_progress'::public.activity_status END;
    next_date := CASE WHEN total=finished THEN latest ELSE NULL END;
    next_progress := CASE WHEN total=finished THEN 100 ELSE 0 END;
    UPDATE public.activities SET status=next_status,actual_completion_date=next_date,progress=next_progress,updated_by=actor
    WHERE id=node.id AND (status,actual_completion_date,progress) IS DISTINCT FROM (next_status,next_date,next_progress);
  END LOOP;
  SELECT count(*), count(*) FILTER (WHERE status='completed'), max(actual_completion_date)
  INTO total,finished,latest FROM private.get_eligible_activities(p_project_id);
  IF total>0 AND total=finished THEN
    UPDATE public.projects SET status='completed',actual_completion_date=greatest(latest,actual_start_date),updated_by=actor WHERE id=p_project_id;
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION private.rollup_activity_completion(uuid) FROM PUBLIC, anon, authenticated;


CREATE OR REPLACE FUNCTION "private"."build_completed_project_report_data"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;

    v_information jsonb;
    v_team jsonb;
    v_closure jsonb;
    v_custom_fields jsonb;
    v_attachments jsonb;
    v_activities jsonb;
    v_variance jsonb;

begin

    v_project :=
        private.require_active_project(p_project_id);

    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Reports are available only for completed projects';

    end if;


    perform private.validate_formal_completion_integrity(
        p_project_id
    );


    v_information :=
        private.get_report_project_information(
            p_project_id
        );

    v_team :=
        private.get_report_team_members(
            p_project_id
        );

    v_closure :=
        private.get_report_closure_details(
            p_project_id
        );

    v_custom_fields :=
        private.get_report_custom_fields(
            p_project_id,
            null::uuid
        );

    v_attachments :=
        private.get_report_attachments(
            p_project_id,
            null::uuid
        );

    v_activities :=
        private.get_report_activity_details(
            p_project_id
        );

    v_variance :=
        private.get_schedule_variance_summary(
            p_project_id
        );


    return jsonb_build_object(

        'report_type',
            'completed_project',

        'project_id',
            p_project_id,

        'project',
            v_information,

        'team',
            v_team,

        'closure',
            v_closure,

        'custom_fields',
            v_custom_fields,

        'attachments',
            v_attachments,

        'activities',
            v_activities,

        'schedule_variance',
            v_variance,

        'metadata',

            jsonb_build_object(

                'data_schema_version', 1,

                'timezone', 'Asia/Colombo',

                'calculation_basis', 'calendar_days',

                'planned_date_source',
                    'locked_planned_baselines',

                'activity_count',
                    jsonb_array_length(v_activities),

                'activity_structure',
                    'ordered_flat_hierarchy',

                'includes_cancelled_activities', true,

                'includes_deleted_activities', false

            )

    );

end;
$$;

CREATE OR REPLACE FUNCTION "private"."prepare_project_report_insert"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_project public.projects;

    v_profile public.profiles;

begin

    v_user_id :=
        private.begin_project_mutation(
            new.project_id
        );


    v_project :=
        private.require_active_project(
            new.project_id
        );


    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Reports require a completed project';

    end if;


    select p.*

    into strict v_profile

    from public.profiles p

    where p.id = v_user_id

      and p.is_active = true

      and p.role = 'project_manager';


    perform private.validate_formal_completion_integrity(
        new.project_id
    );


    if new.generation_reason is not null then

        new.generation_reason :=
            nullif(
                btrim(new.generation_reason),
                ''
            );

    end if;


    if length(new.generation_reason) > 2000 then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report generation reason exceeds 2000 characters';

    end if;


    -- Build the complete authoritative dataset.

    new.report_data :=
        private.build_complete_report_payload(
            new.project_id
        );


    perform private.validate_report_snapshot_payload(

        new.project_id,

        new.report_data

    );


    -- Server-controlled identity and metadata.

    new.id := gen_random_uuid();

    new.generated_at := clock_timestamp();

    new.report_reference :=
        private.generate_project_report_reference(
            new.generated_at
        );

    new.report_type := 'completed_project';

    new.project_code := v_project.project_code;

    new.project_name := v_project.name;

    new.report_title := 'Completed Project Report';

    new.generated_by := v_user_id;

    new.generated_by_name := v_profile.full_name;

    new.generated_by_role := v_profile.role;


    new.data_schema_version :=

        (

            new.report_data #>>
                '{metadata,data_schema_version}'

        )::integer;


    -- Preserve generation metadata inside the hashed payload.

    new.report_data :=

        new.report_data

        || jsonb_build_object(

            'generation',

            jsonb_build_object(

                'report_id', new.id,

                'report_reference',
                    new.report_reference,

                'report_title',
                    new.report_title,

                'generated_at',
                    new.generated_at,

                'generated_by',
                    new.generated_by,

                'generated_by_name',
                    new.generated_by_name,

                'generated_by_role',
                    new.generated_by_role,

                'generation_reason',
                    new.generation_reason

            )

        );


    new.content_hash :=
        private.calculate_report_content_hash(
            new.report_data
        );


    new.content_size_bytes :=
        private.calculate_report_content_size(
            new.report_data
        );


    return new;

end;
$$;

CREATE OR REPLACE FUNCTION "public"."get_project_report_eligibility"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;

    v_can_manage boolean;

    v_is_eligible boolean := false;

    v_report_count bigint;

    v_latest_report jsonb;

    v_blockers jsonb := '[]'::jsonb;

begin

    v_project :=
        private.require_report_project_access(
            p_project_id
        );

    v_can_manage := coalesce(

        private.can_manage_project(p_project_id),

        false

    );


    if v_project.status <> 'completed' then

        v_blockers := jsonb_build_array(

            jsonb_build_object(

                'code', 'project_not_completed',

                'message',
                    'Reports require a completed project'

            )

        );

    else

        begin

            perform
                private.validate_formal_completion_integrity(
                    p_project_id
                );

            v_is_eligible := true;

        exception

            when sqlstate '23514'
              or sqlstate '22023'

            then

                v_blockers := jsonb_build_array(

                    jsonb_build_object(

                        'code',
                            'project_integrity_failed',

                        'message',
                            'Completed project integrity validation failed'

                    )

                );

        end;

    end if;


    select count(*)
    into v_report_count
    from public.project_reports r
    where r.project_id = p_project_id;


    select private.build_project_report_response(
        r,
        false
    )
    into v_latest_report
    from public.project_reports r
    where r.project_id = p_project_id
    order by r.generated_at desc, r.id desc
    limit 1;


    return jsonb_build_object(

        'project_id', p_project_id,

        'project_code', v_project.project_code,

        'project_name', v_project.name,

        'project_status', v_project.status,

        'is_eligible', v_is_eligible,

        'can_preview', v_is_eligible,

        'can_generate',
            v_is_eligible and v_can_manage,

        'can_view_history', true,

        'can_manage_project', v_can_manage,

        'report_count', v_report_count,

        'has_reports', v_report_count > 0,

        'latest_report', v_latest_report,

        'blocker_count',
            jsonb_array_length(v_blockers),

        'blockers', v_blockers

    );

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

    perform private.rollup_activity_completion(p_project_id);

    perform private.set_audit_reason(
        v_previous_reason
    );

    -- Return direct activity IDs in insertion order.

    return v_created_ids;

end;
$$;

CREATE OR REPLACE FUNCTION "public"."update_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text" DEFAULT NULL::"text") RETURNS "public"."activities"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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

    perform private.rollup_activity_completion(p_project_id);

    perform private.set_audit_reason(
        v_previous_reason
    );

    -- Return the latest complete activity record.

    select * into strict v_updated from public.activities where id=p_activity_id;
    return v_updated;

end;
$$;

CREATE OR REPLACE FUNCTION "public"."move_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_new_parent_id" "uuid", "p_new_position" integer, "p_expected_updated_at" timestamp with time zone, "p_expected_source_order" "uuid"[], "p_expected_destination_order" "uuid"[], "p_reason" "text" DEFAULT NULL::"text") RETURNS "public"."activities"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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

    perform private.rollup_activity_completion(p_project_id);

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

CREATE OR REPLACE FUNCTION "public"."delete_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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

    perform private.rollup_activity_completion(p_project_id);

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

CREATE OR REPLACE FUNCTION "public"."create_project"("p_payload" "jsonb") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_user_id uuid;
    v_project_id uuid;
    v_project jsonb;

    v_status public.project_status;
    v_priority public.priority_level;

    v_planned_start date;
    v_planned_completion date;
    v_actual_start date;
    v_actual_completion date;
begin

    -- Authentication and authorization.

    v_user_id := private.require_pm_role();

    perform private.require_json_object(
        p_payload,
        'Project creation payload'
    );

    v_project := p_payload -> 'project';

    perform private.require_json_object(
        v_project,
        'Project'
    );

    -- Validate project status and priority.

    v_status := coalesce(
        v_project ->> 'status',
        'not_started'
    )::public.project_status;

    v_priority := coalesce(
        v_project ->> 'priority',
        'medium'
    )::public.priority_level;

    -- Completion must use the dedicated completion workflow.

    if v_status = 'completed' then
        raise exception
            'Create the project before using the project completion workflow'
            using errcode = '22023';
    end if;

    -- Validate planned dates.

    v_planned_start := private.parse_input_date(
        v_project ->> 'planned_start_date',
        'Project planned start date',
        true
    );

    v_planned_completion := private.parse_input_date(
        v_project ->> 'planned_completion_date',
        'Project planned completion date',
        true
    );

    if v_planned_completion < v_planned_start then
        raise exception
            'Planned completion cannot precede planned start'
            using errcode = '22023';
    end if;

    -- Validate actual dates.

    v_actual_start := private.parse_input_date(
        v_project ->> 'actual_start_date',
        'Project actual start date'
    );

    v_actual_completion := private.parse_input_date(
        v_project ->> 'actual_completion_date',
        'Project actual completion date'
    );

    perform private.validate_actual_dates(
        v_actual_start,
        v_actual_completion
    );

    perform private.set_audit_reason(
        'Initial project creation'
    );

    -- Create the main project.

    insert into public.projects (
        project_code,
        name,
        description,
        objectives,
        scope,
        department,
        category,
        project_manager_id,
        priority,
        status,
        planned_start_date,
        planned_completion_date,
        actual_start_date,
        actual_completion_date,
        remarks,
        created_by,
        updated_by
    )
    values (
        private.require_record_name(
            v_project ->> 'project_code'
        ),
        private.require_record_name(
            v_project ->> 'name'
        ),
        v_project ->> 'description',
        v_project ->> 'objectives',
        v_project ->> 'scope',
        v_project ->> 'department',
        v_project ->> 'category',
        v_user_id,
        v_priority,
        v_status,
        v_planned_start,
        v_planned_completion,
        v_actual_start,
        v_actual_completion,
        v_project ->> 'remarks',
        v_user_id,
        v_user_id
    )
    returning id into v_project_id;

    -- Serialize structural operations.

    perform private.lock_project_structure(
        v_project_id
    );

    -- Initialize team members.

    perform private.initialize_project_team(
        v_project_id,
        coalesce(
            p_payload -> 'team_members',
            '[]'::jsonb
        ),
        v_user_id
    );

    -- Initialize reminder settings.

    perform private.initialize_project_reminders(
        v_project_id,
        coalesce(
            p_payload -> 'reminder_settings',
            '{}'::jsonb
        ),
        v_user_id
    );

    -- Initialize custom field definitions.

    perform private.initialize_custom_field_definitions(
        v_project_id,
        coalesce(
            p_payload -> 'custom_field_definitions',
            '[]'::jsonb
        ),
        v_user_id
    );

    -- Initialize project-level custom field values.

    perform private.initialize_custom_field_values(
        v_project_id,
        null::uuid,
        coalesce(
            p_payload -> 'custom_fields',
            '{}'::jsonb
        ),
        v_user_id
    );

    -- Create all stages and nested sub-parts.

    perform private.insert_activity_tree(
        v_project_id,
        null::uuid,
        coalesce(
            p_payload -> 'activities',
            '[]'::jsonb
        ),
        v_user_id
    );

    -- Restore empty audit context.

    perform private.rollup_activity_completion(v_project_id);

    perform private.set_audit_reason(null);

    return v_project_id;

end;
$$;
COMMIT;
