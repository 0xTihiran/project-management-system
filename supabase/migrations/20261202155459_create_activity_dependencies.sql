
create type public.dependency_type as enum (
    'finish_to_start',
    'start_to_start',
    'finish_to_finish',
    'start_to_finish'
);

create table public.activity_dependencies (
    id uuid primary key
        default gen_random_uuid(),

    project_id uuid not null
        references public.projects(id)
        on delete restrict,

    predecessor_id uuid not null,

    successor_id uuid not null,

    dependency_type public.dependency_type
        not null default 'finish_to_start',

    lag_days integer not null default 0,

    is_active boolean not null default true,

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

    removed_at timestamptz,

    removed_by uuid
        references public.profiles(id)
        on delete restrict,

    constraint dependencies_predecessor_fk
        foreign key (predecessor_id, project_id)
        references public.activities(id, project_id)
        on delete restrict,

    constraint dependencies_successor_fk
        foreign key (successor_id, project_id)
        references public.activities(id, project_id)
        on delete restrict,

    constraint dependencies_no_self_reference
        check (
            predecessor_id <> successor_id
        ),

    constraint dependencies_valid_removal
        check (
            (
                is_active = true
                and removed_at is null
                and removed_by is null
            )
            or
            (
                is_active = false
                and removed_at is not null
                and removed_by is not null
            )
        )
);

create unique index dependencies_active_pair_idx
    on public.activity_dependencies (
        predecessor_id,
        successor_id,
        dependency_type
    )
    where is_active = true;

create index dependencies_project_idx
    on public.activity_dependencies (project_id);

create index dependencies_predecessor_idx
    on public.activity_dependencies (predecessor_id);

create index dependencies_successor_idx
    on public.activity_dependencies (successor_id);

comment on table public.activity_dependencies is
'Optional scheduling relationships between activities in the same project.';

alter table public.activity_dependencies
    enable row level security;

revoke all on table public.activity_dependencies
    from public, anon, authenticated;
