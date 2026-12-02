
create table public.attachments (
    id uuid primary key
        default gen_random_uuid(),

    project_id uuid not null
        references public.projects(id)
        on delete restrict,

    activity_id uuid,

    original_file_name text not null,

    storage_bucket text
        not null default 'project-attachments',

    storage_path text not null,

    mime_type text not null,

    file_size_bytes bigint not null,

    description text,

    uploaded_by uuid not null
        references public.profiles(id)
        on delete restrict,

    uploaded_at timestamptz
        not null default now(),

    is_deleted boolean
        not null default false,

    deleted_at timestamptz,

    deleted_by uuid
        references public.profiles(id)
        on delete restrict,

    deletion_reason text,

    constraint attachments_activity_fk
        foreign key (activity_id, project_id)
        references public.activities(id, project_id)
        on delete restrict,

    constraint attachments_unique_storage_path
        unique (
            storage_bucket,
            storage_path
        ),

    constraint attachments_valid_name
        check (
            char_length(
                btrim(original_file_name)
            ) > 0
        ),

    constraint attachments_valid_size
        check (
            file_size_bytes > 0
        ),

    constraint attachments_valid_bucket
        check (
            storage_bucket = 'project-attachments'
        ),

    constraint attachments_valid_path
        check (
            (
                activity_id is null
                and storage_path =
                    project_id::text
                    || '/general/'
                    || id::text
            )
            or
            (
                activity_id is not null
                and storage_path =
                    project_id::text
                    || '/activities/'
                    || activity_id::text
                    || '/'
                    || id::text
            )
        ),

    constraint attachments_valid_deletion
        check (
            (
                is_deleted = false
                and deleted_at is null
                and deleted_by is null
                and deletion_reason is null
            )
            or
            (
                is_deleted = true
                and deleted_at is not null
                and deleted_by is not null
                and deletion_reason is not null
                and char_length(
                    btrim(deletion_reason)
                ) > 0
            )
        )
);

create index attachments_active_project_idx
    on public.attachments (project_id)
    where is_deleted = false;

create index attachments_active_activity_idx
    on public.attachments (activity_id)
    where is_deleted = false;

create index attachments_uploaded_by_idx
    on public.attachments (uploaded_by);

comment on table public.attachments is
'Metadata for private project and activity documents.';

alter table public.attachments
    enable row level security;

revoke all on table public.attachments
    from public, anon, authenticated;
