
create type public.baseline_date_type as enum (
    'planned_start',
    'planned_completion'
);

create table public.planned_baselines (
    id uuid primary key
        default gen_random_uuid(),

    project_id uuid not null
        references public.projects(id)
        on delete restrict,

    activity_id uuid,

    date_type public.baseline_date_type not null,

    planned_date date not null,

    locked_by uuid not null
        references public.profiles(id)
        on delete restrict,

    locked_at timestamptz
        not null default now(),

    constraint planned_baselines_activity_fk
        foreign key (activity_id, project_id)
        references public.activities(id, project_id)
        on delete restrict,

    constraint planned_baselines_activity_date_type
        check (
            activity_id is null
            or date_type = 'planned_completion'
        )
);

-- One baseline per project-level date type.

create unique index planned_baselines_project_unique_idx
    on public.planned_baselines (
        project_id,
        date_type
    )
    where activity_id is null;

-- One baseline per activity-level date type.

create unique index planned_baselines_activity_unique_idx
    on public.planned_baselines (
        activity_id,
        date_type
    )
    where activity_id is not null;

create index planned_baselines_project_idx
    on public.planned_baselines (project_id);

comment on table public.planned_baselines is
'Original planned dates retained permanently for schedule accountability.';

comment on column public.planned_baselines.activity_id is
'Null indicates a project-level baseline.';

alter table public.planned_baselines
    enable row level security;

revoke all on table public.planned_baselines
    from public, anon, authenticated;
