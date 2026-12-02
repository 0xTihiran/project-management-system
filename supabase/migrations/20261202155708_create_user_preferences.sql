
create type public.project_view_mode as enum (
    'grid',
    'list'
);

create table public.user_preferences (
    user_id uuid primary key
        references public.profiles(id)
        on delete restrict,

    theme public.theme_mode
        not null default 'system',

    project_view public.project_view_mode
        not null default 'grid',

    sidebar_collapsed boolean
        not null default false,

    deadline_popups_enabled boolean
        not null default true,

    reduced_motion boolean
        not null default false,

    page_size integer
        not null default 12,

    created_at timestamptz
        not null default now(),

    updated_at timestamptz
        not null default now(),

    constraint user_preferences_valid_page_size
        check (
            page_size in (12, 24, 48)
        )
);

comment on table public.user_preferences is
'Personal appearance, accessibility and notification preferences.';

alter table public.user_preferences
    enable row level security;

revoke all on table public.user_preferences
    from public, anon, authenticated;
