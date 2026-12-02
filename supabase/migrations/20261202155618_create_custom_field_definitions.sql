
create type public.custom_field_type as enum (
    'text',
    'textarea',
    'number',
    'date',
    'planned_date',
    'select',
    'multi_select',
    'checkbox',
    'url',
    'file',
    'percentage'
);

create type public.custom_field_scope as enum (
    'project',
    'activity',
    'both'
);

create table public.custom_field_definitions (
    id uuid primary key
        default gen_random_uuid(),

    project_id uuid not null
        references public.projects(id)
        on delete restrict,

    field_key text not null,

    field_label text not null,

    description text,

    field_type public.custom_field_type
        not null,

    field_scope public.custom_field_scope
        not null default 'project',

    is_required boolean
        not null default false,

    options jsonb
        not null default '[]'::jsonb,

    sort_order integer
        not null default 0,

    is_active boolean
        not null default true,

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

    constraint custom_definitions_id_project_unique
        unique (id, project_id),

    constraint custom_definitions_unique_key
        unique (project_id, field_key),

    constraint custom_definitions_valid_key
        check (
            field_key ~ '^[a-z][a-z0-9_]*$'
        ),

    constraint custom_definitions_valid_label
        check (
            char_length(btrim(field_label)) > 0
        ),

    constraint custom_definitions_valid_order
        check (
            sort_order >= 0
        ),

    constraint custom_definitions_valid_options
        check (
            case
                when jsonb_typeof(options) <> 'array'
                    then false

                when field_type in (
                    'select',
                    'multi_select'
                )
                    then jsonb_array_length(options) > 0

                else
                    jsonb_array_length(options) = 0
            end
        )
);

create index custom_definitions_active_project_idx
    on public.custom_field_definitions (
        project_id,
        sort_order
    )
    where is_active = true;

comment on table public.custom_field_definitions is
'Project-specific definitions for additional structured fields.';

alter table public.custom_field_definitions
    enable row level security;

revoke all on table public.custom_field_definitions
    from public, anon, authenticated;
