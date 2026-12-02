
create type public.notification_type as enum (
    'project_due_soon',
    'project_due_today',
    'project_overdue'
);

create table public.notification_dismissals (
    id uuid primary key
        default gen_random_uuid(),

    user_id uuid not null
        references public.profiles(id)
        on delete restrict,

    project_id uuid not null
        references public.projects(id)
        on delete restrict,

    notification_type
        public.notification_type not null,

    notification_date date not null,

    dismissed_at timestamptz
        not null default now(),

    constraint notification_dismissals_unique
        unique (
            user_id,
            project_id,
            notification_type,
            notification_date
        )
);

create index notification_dismissals_user_date_idx
    on public.notification_dismissals (
        user_id,
        notification_date desc
    );

create index notification_dismissals_project_idx
    on public.notification_dismissals (project_id);

comment on table public.notification_dismissals is
'Personal daily dismissals of project deadline notifications.';

alter table public.notification_dismissals
    enable row level security;

revoke all on table public.notification_dismissals
    from public, anon, authenticated;
