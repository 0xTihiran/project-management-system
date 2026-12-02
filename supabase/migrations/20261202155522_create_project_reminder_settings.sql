
create table public.project_reminder_settings (
    project_id uuid primary key
        references public.projects(id)
        on delete restrict,

    is_enabled boolean
        not null default true,

    reminder_days integer
        not null default 7,

    notify_due_soon boolean
        not null default true,

    notify_due_today boolean
        not null default true,

    notify_overdue boolean
        not null default true,

    updated_by uuid not null
        references public.profiles(id)
        on delete restrict,

    created_at timestamptz
        not null default now(),

    updated_at timestamptz
        not null default now(),

    constraint reminder_settings_valid_days
        check (
            reminder_days between 1 and 365
        )
);

create index project_reminders_enabled_idx
    on public.project_reminder_settings (
        reminder_days,
        project_id
    )
    where is_enabled = true;

comment on table public.project_reminder_settings is
'Project-level deadline notification configuration.';

alter table public.project_reminder_settings
    enable row level security;

revoke all on table public.project_reminder_settings
    from public, anon, authenticated;
