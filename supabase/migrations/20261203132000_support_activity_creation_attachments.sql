begin;
alter table private.attachment_upload_reservations add column pending_activity_id uuid;
alter table private.attachment_upload_reservations add constraint pending_activity_target_exclusive check (pending_activity_id is null or activity_id is null);
CREATE OR REPLACE FUNCTION public.prepare_pending_activity_attachment(p_project_id uuid, p_pending_activity_id uuid, p_file_name text, p_mime_type text, p_file_size_bytes bigint, p_description text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare

    v_actor uuid;

    v_id uuid := gen_random_uuid();

    v_path text;

    v_expiry timestamptz :=
        clock_timestamp() + interval '30 minutes';

begin

    v_actor := private.begin_project_mutation(
        p_project_id
    );


    if p_pending_activity_id is null or exists (select 1 from public.activities where id = p_pending_activity_id) then
        raise exception 'Invalid pending activity identifier' using errcode = '22023';
    end if;
    perform private.validate_activity_creation_context(p_project_id, null);


    perform private.validate_attachment_upload_input(
        p_file_name,
        p_mime_type,
        p_file_size_bytes
    );


    if length(p_description) > 5000 then

        raise exception using
            errcode = '22023',
            message = 'Attachment description too long';

    end if;


    -- Limit outstanding reservations per user.

    perform pg_advisory_xact_lock(
        hashtextextended(
            'attachment-upload:' || v_actor::text,
            0
        )
    );


    if (

        select count(*)

        from private.attachment_upload_reservations r

        where r.requested_by = v_actor

          and r.finalized_at is null

          and r.cancelled_at is null

          and r.expires_at > clock_timestamp()

    ) >= 20 then

        raise exception using
            errcode = '22023',
            message = 'Too many pending attachment uploads';

    end if;


    v_path := case

        when p_pending_activity_id is null then

            p_project_id::text
                || '/general/'
                || v_id::text

        else

            p_project_id::text
                || '/activities/'
                || p_pending_activity_id::text
                || '/'
                || v_id::text

    end;


    insert into private.attachment_upload_reservations (

        id,
        project_id,
        pending_activity_id,
        requested_by,
        original_file_name,
        mime_type,
        file_size_bytes,
        description,
        storage_path,
        expires_at

    )
    values (

        v_id,
        p_project_id,
        p_pending_activity_id,
        v_actor,
        btrim(p_file_name),
        p_mime_type,
        p_file_size_bytes,
        nullif(btrim(p_description), ''),
        v_path,
        v_expiry

    );


    return jsonb_build_object(

        'upload_id', v_id,

        'storage_bucket', 'project-attachments',

        'storage_path', v_path,

        'expires_at', v_expiry,

        'mime_type', p_mime_type,

        'file_size_bytes', p_file_size_bytes,

        'upsert', false

    );

end;
$function$;

CREATE OR REPLACE FUNCTION public.finalize_attachment_upload(p_upload_id uuid, p_field_definition_id uuid DEFAULT NULL::uuid, p_field_snapshot_token text DEFAULT NULL::text, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare

    v_actor uuid;

    v_reservation
        private.attachment_upload_reservations;

    v_attachment public.attachments;

    v_object storage.objects;

    v_previous_reason text;

    v_field_result jsonb;

begin

    v_actor := private.require_active_user();


    select r.*

    into v_reservation

    from private.attachment_upload_reservations r

    where r.id = p_upload_id

      and r.requested_by = v_actor;


    if not found then

        raise exception using
            errcode = '42501',
            message = 'Upload authorization unavailable';

    end if;


    perform private.begin_project_mutation(
        v_reservation.project_id
    );


    select r.*

    into strict v_reservation

    from private.attachment_upload_reservations r

    where r.id = p_upload_id

    for update;


    if v_reservation.pending_activity_id is not null then
        raise exception 'Pending activity attachment must be registered during activity creation' using errcode = '22023';
    end if;
    -- Safe retry after a successful registration.

    if v_reservation.finalized_at is not null then

        select a.*

        into v_attachment

        from public.attachments a

        where a.id = p_upload_id

          and not a.is_deleted;


        if not found then

            raise exception using
                errcode = '22023',
                message = 'Registered attachment unavailable';

        end if;


        return private.build_attachment_response(
            v_attachment
        ) || jsonb_build_object(
            'already_finalized', true
        );

    end if;


    if v_reservation.cancelled_at is not null

       or v_reservation.expires_at <= clock_timestamp()

    then

        raise exception using
            errcode = '22023',
            message = 'Upload authorization expired or cancelled';

    end if;


    perform private.validate_attachment_target(

        v_reservation.project_id,

        v_reservation.activity_id

    );


    select o.*

    into v_object

    from storage.objects o

    where o.bucket_id = 'project-attachments'

      and o.name = v_reservation.storage_path;


    if not found then

        raise exception using
            errcode = '22023',
            message = 'Uploaded file not found';

    end if;


    -- Verify storage-recorded owner, size and MIME type.

    if v_object.owner_id

        is distinct from v_actor::text

    then

        raise exception using
            errcode = '42501',
            message = 'Uploaded file ownership mismatch';

    end if;


    if (

        v_object.metadata ->> 'size'

    )::bigint is distinct from
        v_reservation.file_size_bytes

    or (

        v_object.metadata ->> 'mimetype'

    ) is distinct from
        v_reservation.mime_type

    then

        raise exception using
            errcode = '23514',
            message = 'Uploaded file metadata mismatch';

    end if;


    if (

        p_field_definition_id is null

    ) <> (

        p_field_snapshot_token is null

    ) then

        raise exception using
            errcode = '22023',
            message = 'Custom field and snapshot token must be provided together';

    end if;


    if p_field_definition_id is not null

       and not exists (

           select 1

           from public.custom_field_definitions d

           where d.id = p_field_definition_id

             and d.project_id =
                 v_reservation.project_id

             and d.is_active

             and d.field_type = 'file'

       )

    then

        raise exception using
            errcode = '22023',
            message = 'Invalid file custom field';

    end if;


    v_previous_reason := private.get_audit_reason();


    perform private.set_audit_reason(

        coalesce(

            nullif(btrim(p_reason), ''),

            'Attachment uploaded'

        )

    );


    insert into public.attachments (

        id,
        project_id,
        activity_id,
        original_file_name,
        storage_bucket,
        storage_path,
        mime_type,
        file_size_bytes,
        description,
        uploaded_by

    )
    values (

        v_reservation.id,
        v_reservation.project_id,
        v_reservation.activity_id,
        v_reservation.original_file_name,
        'project-attachments',
        v_reservation.storage_path,
        v_reservation.mime_type,
        v_reservation.file_size_bytes,
        v_reservation.description,
        v_actor

    )
    returning * into v_attachment;


    if p_field_definition_id is not null then

        v_field_result :=
            public.upsert_custom_field_value(

                v_reservation.project_id,

                v_reservation.activity_id,

                p_field_definition_id,

                to_jsonb(v_attachment.id::text),

                p_field_snapshot_token,

                coalesce(
                    nullif(btrim(p_reason), ''),
                    'Attachment assigned to custom field'
                )

            );

    end if;


    update private.attachment_upload_reservations

    set finalized_at = clock_timestamp()

    where id = p_upload_id;


    perform private.set_audit_reason(
        v_previous_reason
    );


    return private.build_attachment_response(
        v_attachment
    ) || jsonb_build_object(

        'already_finalized', false,

        'custom_field_result', v_field_result

    );

end;
$function$;

CREATE OR REPLACE FUNCTION private.insert_activity_tree(p_project_id uuid, p_parent_id uuid, p_activities jsonb, p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
            id,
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
            coalesce((v_activity ->> 'pending_activity_id')::uuid, gen_random_uuid()),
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
$function$;

CREATE OR REPLACE FUNCTION private.can_upload_attachment_object(p_bucket_id text, p_storage_path text)
 RETURNS boolean
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

    select
        p_bucket_id = 'project-attachments'
        and exists (

            select 1

            from private.attachment_upload_reservations r

            join public.projects p
                on p.id = r.project_id

            where r.storage_path = p_storage_path

              and r.requested_by = auth.uid()

              and r.finalized_at is null

              and r.cancelled_at is null

              and r.expires_at > clock_timestamp()

              and not p.is_deleted

              and private.can_manage_project(p.id)

              and (

                  (r.activity_id is null and (r.pending_activity_id is null or not exists (select 1 from public.activities a where a.id = r.pending_activity_id)))

                  or exists (

                      select 1

                      from public.activities a

                      where a.id = r.activity_id

                        and a.project_id = p.id

                        and not a.is_deleted

                  )

              )

        );

$function$;

revoke all on function public.prepare_pending_activity_attachment(uuid,uuid,text,text,bigint,text) from public, anon, authenticated;
grant execute on function public.prepare_pending_activity_attachment(uuid,uuid,text,text,bigint,text) to authenticated;
commit;
