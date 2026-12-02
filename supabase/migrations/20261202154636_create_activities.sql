
create table public.activities (
    id uuid primary key
        default gen_random_uuid(),

    project_id uuid not null
        references public.projects(id)
        on delete restrict,

    parent_id uuid,

    name text not null,

    description text,

    sort_order integer not null default 0,

    owner_id uuid
        references public.profiles(id)
        on delete restrict,

    department text,

    priority public.priority_level
        not null default 'medium',

    status public.activity_status
        not null default 'not_started',

    progress numeric(5, 2)
        not null default 0,

    planned_completion_date date not null,

    actual_completion_date date,

    remarks text,

    is_deleted boolean
        not null default false,

    deleted_at timestamptz,

    deleted_by uuid
        references public.profiles(id)
        on delete restrict,

    deletion_reason text,

    created_by uuid not null
        references public.profiles(id)
        on delete restrict,

    updated_by uuid not null
        references public.profiles(id)
        on delete restrict,

    created_at timestamptz
        not null default now(),

    updated_at timestamptz
        not null default now(),

    -- Supports a same-project parent reference.

    constraint activities_id_project_unique
        unique (id, project_id),

    -- Parent and child must belong to
    -- the same project.

    constraint activities_parent_project_fk
        foreign key (parent_id, project_id)
        references public.activities(id, project_id)
        on delete restrict,

    constraint activities_name_not_empty
        check (
            char_length(btrim(name)) > 0
        ),

    constraint activities_valid_sort_order
        check (sort_order >= 0),

    constraint activities_valid_progress
        check (
            progress >= 0
            and progress <= 100
        ),

    constraint activities_no_self_parent
        check (
            parent_id is null
            or parent_id <> id
        ),

    constraint activities_completed_actual_date
        check (
            status <> 'completed'
            or actual_completion_date is not null
        ),

    constraint activities_completed_progress
        check (
            status <> 'completed'
            or progress = 100
        ),

    constraint activities_valid_deletion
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

comment on table public.activities is
'Recursive project stages and nested sub-parts.';

comment on column public.activities.parent_id is
'Null identifies a main stage. Non-null identifies a nested sub-part.';

comment on column public.activities.sort_order is
'Display order among activities sharing the same parent.';

comment on column public.activities.progress is
'Manually recorded activity progress. Parent progress is calculated from descendants.';

comment on column public.activities.planned_completion_date is
'Original planned completion date. Must become immutable after creation.';

alter table public.activities
    enable row level security;

revoke all on table public.activities
    from public, anon, authenticated;
