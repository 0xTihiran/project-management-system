
-- ============================================================
-- Private attachment storage and attachment management
-- ============================================================


-- 1. Private storage bucket.

insert into storage.buckets (
    id,
    name,
    public,
    file_size_limit,
    allowed_mime_types
)
values (
    'project-attachments',
    'project-attachments',
    false,
    26214400,
    array[
        'application/pdf',
        'application/msword',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'application/vnd.ms-excel',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'application/vnd.ms-powerpoint',
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'text/plain',
        'text/csv',
        'image/jpeg',
        'image/png',
        'image/webp'
    ]::text[]
)
on conflict (id) do update
set
    public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;


-- 2. Internal upload reservation table.

create table private.attachment_upload_reservations (

    id uuid primary key default gen_random_uuid(),

    project_id uuid not null
        references public.projects(id)
        on delete restrict,

    activity_id uuid
        references public.activities(id)
        on delete restrict,

    requested_by uuid not null
        references public.profiles(id)
        on delete restrict,

    original_file_name text not null,

    mime_type text not null,

    file_size_bytes bigint not null,

    description text,

    storage_path text not null unique,

    created_at timestamptz not null
        default clock_timestamp(),

    expires_at timestamptz not null,

    finalized_at timestamptz,

    cancelled_at timestamptz,

    constraint upload_reservation_valid_size
        check (
            file_size_bytes between 1 and 26214400
        ),

    constraint upload_reservation_valid_expiry
        check (expires_at > created_at),

    constraint upload_reservation_valid_state
        check (
            finalized_at is null
            or cancelled_at is null
        )

);

alter table private.attachment_upload_reservations
    enable row level security;

revoke all on table
    private.attachment_upload_reservations
from public, anon, authenticated;


create index attachment_upload_reservations_user_idx
    on private.attachment_upload_reservations (
        requested_by,
        expires_at
    )
    where finalized_at is null
      and cancelled_at is null;


create index attachment_upload_reservations_cleanup_idx
    on private.attachment_upload_reservations (
        expires_at
    )
    where finalized_at is null;


-- 3. Validate attachment target.

create function private.validate_attachment_target(
    p_project_id uuid,
    p_activity_id uuid
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin

    perform private.require_active_project(
        p_project_id
    );

    if p_activity_id is not null then

        perform private.require_active_activity(
            p_project_id,
            p_activity_id
        );

    end if;

end;
$function$;


-- 4. Validate upload metadata.

create function private.validate_attachment_upload_input(
    p_file_name text,
    p_mime_type text,
    p_file_size_bytes bigint
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin

    if p_file_name is null
       or length(btrim(p_file_name)) not between 1 and 255
       or strpos(p_file_name, '/') > 0
       or strpos(p_file_name, chr(92)) > 0
       or p_file_name ~ '[[:cntrl:]]'
       or btrim(p_file_name) in ('.', '..')
    then

        raise exception using
            errcode = '22023',
            message = 'Invalid attachment filename';

    end if;


    if p_file_size_bytes is null
       or p_file_size_bytes not between 1 and 26214400
    then

        raise exception using
            errcode = '22023',
            message = 'Attachment exceeds allowed file size';

    end if;


    if not exists (

        select 1
        from storage.buckets b
        where b.id = 'project-attachments'
          and p_mime_type = any(b.allowed_mime_types)

    ) then

        raise exception using
            errcode = '22023',
            message = 'Unsupported attachment file type';

    end if;

end;
$function$;


-- 5. Storage upload authorization.
--
-- This helper is callable by the Storage RLS policy.
-- It exposes only a boolean authorization result.

create function private.can_upload_attachment_object(
    p_bucket_id text,
    p_storage_path text
)
returns boolean
language sql
volatile
security definer
set search_path = ''
as $function$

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

                  r.activity_id is null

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


-- 6. Storage download authorization.

create function private.can_download_attachment_object(
    p_bucket_id text,
    p_storage_path text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$

    select
        p_bucket_id = 'project-attachments'
        and exists (

            select 1

            from public.attachments a

            where a.storage_bucket = p_bucket_id

              and a.storage_path = p_storage_path

              and not a.is_deleted

              and private.can_access_project(
                  a.project_id
              )

              and (

                  a.activity_id is null

                  or exists (

                      select 1

                      from public.activities activity

                      where activity.id = a.activity_id

                        and activity.project_id =
                            a.project_id

                        and not activity.is_deleted

                  )

              )

        );

$function$;


-- 7. Storage RLS policies.
--
-- Restrictive policies protect this bucket even if
-- another permissive storage policy exists.


create policy pms_attachment_insert_allow
on storage.objects
as permissive
for insert
to authenticated
with check (

    bucket_id = 'project-attachments'

    and private.can_upload_attachment_object(
        bucket_id,
        name
    )

);


create policy pms_attachment_insert_guard
on storage.objects
as restrictive
for insert
to authenticated
with check (

    bucket_id <> 'project-attachments'

    or private.can_upload_attachment_object(
        bucket_id,
        name
    )

);


create policy pms_attachment_select_allow
on storage.objects
as permissive
for select
to authenticated
using (

    bucket_id = 'project-attachments'

    and private.can_download_attachment_object(
        bucket_id,
        name
    )

);


create policy pms_attachment_select_guard
on storage.objects
as restrictive
for select
to authenticated
using (

    bucket_id <> 'project-attachments'

    or private.can_download_attachment_object(
        bucket_id,
        name
    )

);


-- Prevent overwriting, moving and renaming objects.

create policy pms_attachment_update_guard
on storage.objects
as restrictive
for update
to authenticated
using (
    bucket_id <> 'project-attachments'
)
with check (
    bucket_id <> 'project-attachments'
);


-- Application users cannot physically delete files.

create policy pms_attachment_delete_guard
on storage.objects
as restrictive
for delete
to authenticated
using (
    bucket_id <> 'project-attachments'
);


-- Explicitly protect against anonymous access.

create policy pms_attachment_anonymous_guard
on storage.objects
as restrictive
for all
to anon
using (
    bucket_id <> 'project-attachments'
)
with check (
    bucket_id <> 'project-attachments'
);


-- 8. Standard attachment response.

create function private.build_attachment_response(
    p_attachment public.attachments
)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $function$

    select jsonb_build_object(

        'attachment_id', p_attachment.id,

        'project_id', p_attachment.project_id,

        'activity_id', p_attachment.activity_id,

        'original_file_name',
            p_attachment.original_file_name,

        'storage_bucket',
            p_attachment.storage_bucket,

        'storage_path',
            p_attachment.storage_path,

        'mime_type',
            p_attachment.mime_type,

        'file_size_bytes',
            p_attachment.file_size_bytes,

        'description',
            p_attachment.description,

        'uploaded_by',
            p_attachment.uploaded_by,

        'uploaded_by_name', (

            select p.full_name

            from public.profiles p

            where p.id = p_attachment.uploaded_by

        ),

        'uploaded_at',
            p_attachment.uploaded_at,

        'is_deleted',
            p_attachment.is_deleted,

        'snapshot_token',

            encode(

                sha256(

                    convert_to(
                        to_jsonb(p_attachment)::text,
                        'UTF8'
                    )

                ),

                'hex'

            ),

        'can_manage',

            private.can_manage_project(
                p_attachment.project_id
            )

    );

$function$;


-- 9. Prepare attachment upload.

create function public.prepare_attachment_upload(

    p_project_id uuid,

    p_activity_id uuid,

    p_file_name text,

    p_mime_type text,

    p_file_size_bytes bigint,

    p_description text default null

)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $function$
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


    perform private.validate_attachment_target(
        p_project_id,
        p_activity_id
    );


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

        when p_activity_id is null then

            p_project_id::text
                || '/general/'
                || v_id::text

        else

            p_project_id::text
                || '/activities/'
                || p_activity_id::text
                || '/'
                || v_id::text

    end;


    insert into private.attachment_upload_reservations (

        id,
        project_id,
        activity_id,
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
        p_activity_id,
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


-- 10. Finalize attachment registration.
--
-- Optional custom field assignment is performed in
-- the same database transaction.

create function public.finalize_attachment_upload(

    p_upload_id uuid,

    p_field_definition_id uuid default null,

    p_field_snapshot_token text default null,

    p_reason text default null

)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $function$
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

                p_field_definition_id,

                v_reservation.activity_id,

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


-- 11. Cancel unfinished upload.
--
-- Physical cleanup is performed separately through
-- the Storage API by a trusted backend process.

create function public.cancel_attachment_upload(
    p_upload_id uuid
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare

    v_actor uuid;

    v_reservation
        private.attachment_upload_reservations;

begin

    v_actor := private.require_active_user();


    select r.*

    into v_reservation

    from private.attachment_upload_reservations r

    where r.id = p_upload_id

      and r.requested_by = v_actor

    for update;


    if not found then

        raise exception using
            errcode = '42501',
            message = 'Upload authorization unavailable';

    end if;


    if v_reservation.finalized_at is not null then

        raise exception using
            errcode = '22023',
            message = 'Registered attachment cannot be cancelled';

    end if;


    update private.attachment_upload_reservations

    set cancelled_at = coalesce(
        cancelled_at,
        clock_timestamp()
    )

    where id = p_upload_id;


    return jsonb_build_object(

        'upload_id', p_upload_id,

        'cancelled', true,

        'cleanup_pending', true

    );

end;
$function$;


-- 12. List authorized attachments.

create function public.list_attachments(

    p_project_id uuid,

    p_activity_id uuid default null,

    p_include_activity_attachments boolean default false,

    p_limit integer default 24,

    p_offset integer default 0

)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_result jsonb;

begin

    perform private.require_active_user();


    if not private.can_access_project(
        p_project_id
    ) then

        raise exception using
            errcode = '42501',
            message = 'Attachment access denied';

    end if;


    perform private.validate_attachment_target(
        p_project_id,
        p_activity_id
    );


    if p_limit is null
       or p_limit not between 1 and 100
       or p_offset is null
       or p_offset < 0
       or p_include_activity_attachments is null
    then

        raise exception using
            errcode = '22023',
            message = 'Invalid attachment list parameters';

    end if;


    with filtered as materialized (

        select a.*

        from public.attachments a

        where a.project_id = p_project_id

          and not a.is_deleted

          and (

              a.activity_id is not distinct from
                  p_activity_id

              or (

                  p_activity_id is null

                  and p_include_activity_attachments

              )

          )

          and (

              a.activity_id is null

              or exists (

                  select 1

                  from public.activities activity

                  where activity.id = a.activity_id

                    and not activity.is_deleted

              )

          )

    ),

    paginated as (

        select f.*

        from filtered f

        order by f.uploaded_at desc, f.id desc

        limit p_limit

        offset p_offset

    )

    select jsonb_build_object(

        'project_id', p_project_id,

        'activity_id', p_activity_id,

        'attachments', coalesce(

            (

                select jsonb_agg(

                    private.build_attachment_response(p)

                    order by p.uploaded_at desc, p.id desc

                )

                from paginated p

            ),

            '[]'::jsonb

        ),

        'total_count',

            (select count(*) from filtered),

        'returned_count',

            (select count(*) from paginated),

        'limit', p_limit,

        'offset', p_offset,

        'has_more',

            (select count(*) from filtered)
                > p_offset::bigint + p_limit

    )

    into v_result;


    return v_result;

end;
$function$;


-- 13. Retrieve individual attachment.

create function public.get_attachment_details(
    p_attachment_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_attachment public.attachments;

begin

    perform private.require_active_user();


    select a.*

    into v_attachment

    from public.attachments a

    where a.id = p_attachment_id

      and not a.is_deleted

      and private.can_download_attachment_object(

          a.storage_bucket,

          a.storage_path

      );


    if not found then

        raise exception using
            errcode = '42501',
            message = 'Attachment unavailable';

    end if;


    return private.build_attachment_response(
        v_attachment
    );

end;
$function$;


-- 14. Update attachment description.

create function public.update_attachment_description(

    p_project_id uuid,

    p_attachment_id uuid,

    p_description text,

    p_snapshot_token text,

    p_reason text default null

)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare

    v_attachment public.attachments;

    v_previous_reason text;

    v_description text :=
        nullif(btrim(p_description), '');

begin

    perform private.begin_project_mutation(
        p_project_id
    );


    select a.*

    into v_attachment

    from public.attachments a

    where a.id = p_attachment_id

      and a.project_id = p_project_id

      and not a.is_deleted

    for update;


    if not found then

        raise exception using
            errcode = '22023',
            message = 'Attachment unavailable';

    end if;


    perform private.validate_attachment_target(

        p_project_id,

        v_attachment.activity_id

    );


    perform private.validate_custom_field_snapshot(

        private.build_attachment_response(
            v_attachment
        ) ->> 'snapshot_token',

        p_snapshot_token

    );


    if length(v_description) > 5000 then

        raise exception using
            errcode = '22023',
            message = 'Attachment description too long';

    end if;


    if v_description is not distinct from
        v_attachment.description
    then

        return private.build_attachment_response(
            v_attachment
        ) || jsonb_build_object(
            'changed', false
        );

    end if;


    v_previous_reason := private.get_audit_reason();


    perform private.set_audit_reason(

        coalesce(
            nullif(btrim(p_reason), ''),
            'Attachment description updated'
        )

    );


    update public.attachments

    set description = v_description

    where id = p_attachment_id

    returning * into v_attachment;


    perform private.set_audit_reason(
        v_previous_reason
    );


    return private.build_attachment_response(
        v_attachment
    ) || jsonb_build_object(
        'changed', true
    );

end;
$function$;


-- 15. Controlled attachment soft deletion.

create function public.delete_attachment(

    p_project_id uuid,

    p_attachment_id uuid,

    p_snapshot_token text,

    p_reason text

)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare

    v_actor uuid;

    v_attachment public.attachments;

    v_reason text;

    v_previous_reason text;

begin

    v_actor := private.begin_project_mutation(
        p_project_id
    );


    v_reason := private.require_deletion_reason(
        p_reason
    );


    select a.*

    into v_attachment

    from public.attachments a

    where a.id = p_attachment_id

      and a.project_id = p_project_id

      and not a.is_deleted

    for update;


    if not found then

        raise exception using
            errcode = '22023',
            message = 'Attachment unavailable';

    end if;


    perform private.validate_custom_field_snapshot(

        private.build_attachment_response(
            v_attachment
        ) ->> 'snapshot_token',

        p_snapshot_token

    );


    -- Active file custom field references must first
    -- be removed or replaced.

    if exists (

        select 1

        from public.custom_field_values v

        join public.custom_field_definitions d

            on d.id = v.field_definition_id

        where v.project_id = p_project_id

          and d.is_active

          and d.field_type = 'file'

          and v.field_value =
              to_jsonb(p_attachment_id::text)

          and (

              v.activity_id is null

              or exists (

                  select 1

                  from public.activities a

                  where a.id = v.activity_id

                    and not a.is_deleted

              )

          )

    ) then

        raise exception using
            errcode = '23514',
            message = 'Attachment is referenced by an active file custom field';

    end if;


    v_previous_reason := private.get_audit_reason();


    perform private.set_audit_reason(
        v_reason
    );


    update public.attachments

    set

        is_deleted = true,

        deleted_at = clock_timestamp(),

        deleted_by = v_actor,

        deletion_reason = v_reason

    where id = p_attachment_id;


    perform private.enforce_project_required_custom_fields(
        p_project_id
    );


    perform private.set_audit_reason(
        v_previous_reason
    );


    return jsonb_build_object(

        'attachment_id', p_attachment_id,

        'project_id', p_project_id,

        'deleted', true,

        'physical_file_preserved', true

    );

end;
$function$;


-- 16. Protect private functions.

revoke all on function

    private.validate_attachment_target(uuid,uuid),

    private.validate_attachment_upload_input(
        text,text,bigint
    ),

    private.can_upload_attachment_object(text,text),

    private.can_download_attachment_object(text,text),

    private.build_attachment_response(
        public.attachments
    )

from public, anon, authenticated;


-- Only the two boolean Storage policy helpers
-- require authenticated execution permissions.

grant execute on function

    private.can_upload_attachment_object(text,text),

    private.can_download_attachment_object(text,text)

to authenticated;


-- Private schema remains inaccessible directly.

revoke all on schema private
from public, anon, authenticated;


-- 17. Explicit public attachment RPC allowlist.

do $permissions$
declare

    v_signature text;

    v_function regprocedure;

begin

    foreach v_signature in array array[

        'public.prepare_attachment_upload(uuid,uuid,text,text,bigint,text)',

        'public.finalize_attachment_upload(uuid,uuid,text,text)',

        'public.cancel_attachment_upload(uuid)',

        'public.list_attachments(uuid,uuid,boolean,integer,integer)',

        'public.get_attachment_details(uuid)',

        'public.update_attachment_description(uuid,uuid,text,text,text)',

        'public.delete_attachment(uuid,uuid,text,text)'

    ]

    loop

        v_function := to_regprocedure(v_signature);

        if v_function is null then

            raise exception
                'Attachment RPC missing: %',
                v_signature;

        end if;


        execute format(

            'REVOKE ALL ON FUNCTION %s
             FROM PUBLIC, anon, authenticated',

            v_function

        );


        execute format(

            'GRANT EXECUTE ON FUNCTION %s
             TO authenticated',

            v_function

        );

    end loop;

end;
$permissions$;


-- 18. Preserve metadata table restrictions.

revoke all on table public.attachments
from public, anon, authenticated;


-- 19. Verify final authorization configuration.

do $security$
declare

    v_rpc_count integer;

begin

    select count(*)

    into v_rpc_count

    from pg_proc p

    join pg_namespace n
        on n.oid = p.pronamespace

    where n.nspname = 'public'

      and p.prokind = 'f'

      and p.prosecdef

      and not exists (

          select 1

          from pg_depend d

          where d.classid = 'pg_proc'::regclass

            and d.objid = p.oid

            and d.refclassid =
                'pg_extension'::regclass

            and d.deptype = 'e'

      )

      and has_function_privilege(
          'authenticated',
          p.oid,
          'EXECUTE'
      );


    if v_rpc_count <> 61 then

        raise exception

            'Expected 61 authenticated public RPCs, found %',

            v_rpc_count;

    end if;


    if exists (

        select 1

        from storage.buckets

        where id = 'project-attachments'

          and public

    ) then

        raise exception
            'Attachment bucket must remain private';

    end if;


    if has_schema_privilege(

        'authenticated',

        'private',

        'USAGE'

    )

    or has_table_privilege(

        'authenticated',

        'public.attachments',

        'SELECT, INSERT, UPDATE, DELETE, TRUNCATE'

    )

    then

        raise exception
            'Unexpected direct attachment privileges';

    end if;


    raise notice
        'Private attachment authorization configured';

    raise notice
        'Total authenticated public RPCs: %',
        v_rpc_count;

end;
$security$;
