BEGIN;
ALTER TABLE public.activities DROP CONSTRAINT activities_completed_actual_date;
ALTER TABLE public.projects DROP CONSTRAINT projects_completed_actual_date;
CREATE OR REPLACE FUNCTION "private"."rollup_activity_completion"("p_project_id" "uuid") RETURNS "void"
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

    


    perform private.validate_actual_dates(

        v_project.actual_start_date,

        v_project.actual_completion_date

    );


    -- Validate all eligible activities.

    select

        count(*),

        count(*) filter (

            where a.status <> 'completed'

               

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

CREATE OR REPLACE FUNCTION "private"."insert_activity_tree"("p_project_id" "uuid", "p_parent_id" "uuid", "p_activities" "jsonb", "p_user_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare

    v_activity jsonb;
    v_children jsonb;

    v_activity_id uuid;
    v_upload_id uuid;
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
            id,
            project_id,
            parent_id,
            name,
            description,
            sort_order,
            owner_id,
            responsible,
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
            coalesce((v_activity ->> 'pending_activity_id')::uuid, gen_random_uuid()),
            p_project_id,
            p_parent_id,
            private.require_record_name(
                v_activity ->> 'name'
            ),
            v_activity ->> 'description',
            v_sort_order,
            v_owner_id,
            private.normalize_responsible(v_activity -> 'responsible'),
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

        for v_upload_id in
            select (x.value #>> '{}')::uuid
            from jsonb_array_elements(coalesce(v_activity -> 'pending_upload_ids', '[]'::jsonb)) x(value)
        loop
            update private.attachment_upload_reservations
            set activity_id = v_activity_id, pending_activity_id = null
            where id = v_upload_id and project_id = p_project_id
              and requested_by = p_user_id and pending_activity_id = v_activity_id
              and finalized_at is null and cancelled_at is null and expires_at > clock_timestamp();
            if not found then
                raise exception 'Invalid pending activity upload' using errcode = '42501';
            end if;
            perform public.finalize_attachment_upload(v_upload_id, null, null, null);
        end loop;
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
$$;
COMMIT;
