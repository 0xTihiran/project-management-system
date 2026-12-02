
create table public.project_members (
    id uuid primary key
        default gen_random_uuid(),

    project_id uuid not null
        references public.projects(id)
        on delete restrict,

    user_id uuid not null
        references public.profiles(id)
        on delete restrict,

    assigned_by uuid not null
        references public.profiles(id)
        on delete restrict,

    assigned_at timestamptz
        not null default now(),

    is_active boolean
        not null default true,

    removed_at timestamptz,

    removed_by uuid
        references public.profiles(id)
        on delete restrict,

    constraint project_members_unique_user
        unique (project_id, user_id),

    constraint project_members_valid_removal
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

comment on table public.project_members is
'Controls additional authorized user membership for each project.';

comment on column public.project_members.is_active is
'Inactive membership must not grant project access.';

alter table public.project_members
    enable row level security;

revoke all on table public.project_members
    from public, anon, authenticated;
