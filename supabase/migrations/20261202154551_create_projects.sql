
create table public.projects (
    id uuid primary key
        default gen_random_uuid(),

    project_code text not null unique,

    name text not null,

    description text,

    objectives text,

    scope text,

    department text,

    category text,

    project_manager_id uuid not null
        references public.profiles(id)
        on delete restrict,

    priority public.priority_level
        not null default 'medium',

    status public.project_status
        not null default 'not_started',

    planned_start_date date not null,

    planned_completion_date date not null,

    actual_start_date date,

    actual_completion_date date,

    remarks text,

    is_deleted boolean not null default false,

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

    created_at timestamptz not null default now(),

    updated_at timestamptz not null default now(),

    constraint projects_code_not_empty
        check (
            char_length(btrim(project_code)) > 0
        ),

    constraint projects_name_not_empty
        check (
            char_length(btrim(name)) > 0
        ),

    constraint projects_valid_planned_dates
        check (
            planned_completion_date >=
            planned_start_date
        ),

    constraint projects_valid_actual_dates
        check (
            actual_completion_date is null
            or actual_start_date is null
            or actual_completion_date >=
               actual_start_date
        ),

    constraint projects_completed_actual_date
        check (
            status <> 'completed'
            or actual_completion_date is not null
        ),

    constraint projects_valid_deletion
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

comment on table public.projects is
'Main PMS project records with planned dates and soft deletion.';

comment on column public.projects.planned_start_date is
'Original planned start date. Must become immutable after creation.';

comment on column public.projects.planned_completion_date is
'Original planned completion date. Must become immutable after creation.';

comment on column public.projects.is_deleted is
'Soft deletion flag. Deleted projects are excluded from operational views.';

alter table public.projects
    enable row level security;

revoke all on table public.projects
    from public, anon, authenticated;
