
create table public.custom_field_values (
    id uuid primary key
        default gen_random_uuid(),

    project_id uuid not null
        references public.projects(id)
        on delete restrict,

    activity_id uuid,

    field_definition_id uuid not null,

    field_value jsonb not null,

    is_locked boolean
        not null default false,

    locked_at timestamptz,

    locked_by uuid
        references public.profiles(id)
        on delete restrict,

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

    constraint custom_values_definition_fk
        foreign key (
            field_definition_id,
            project_id
        )
        references public.custom_field_definitions (
            id,
            project_id
        )
        on delete restrict,

    constraint custom_values_activity_fk
        foreign key (activity_id, project_id)
        references public.activities(id, project_id)
        on delete restrict,

    constraint custom_values_not_json_null
        check (
            field_value <> 'null'::jsonb
        ),

    constraint custom_values_valid_lock
        check (
            (
                is_locked = false
                and locked_at is null
                and locked_by is null
            )
            or
            (
                is_locked = true
                and locked_at is not null
                and locked_by is not null
            )
        )
);

-- One value per project-level field.

create unique index custom_values_project_unique_idx
    on public.custom_field_values (
        project_id,
        field_definition_id
    )
    where activity_id is null;

-- One value per activity-level field.

create unique index custom_values_activity_unique_idx
    on public.custom_field_values (
        activity_id,
        field_definition_id
    )
    where activity_id is not null;

create index custom_values_project_idx
    on public.custom_field_values (project_id);

create index custom_values_definition_idx
    on public.custom_field_values (
        field_definition_id
    );

comment on table public.custom_field_values is
'Structured custom field values for projects and activities.';

comment on column public.custom_field_values.is_locked is
'Permanent lock for saved planned-date custom fields.';

alter table public.custom_field_values
    enable row level security;

revoke all on table public.custom_field_values
    from public, anon, authenticated;
