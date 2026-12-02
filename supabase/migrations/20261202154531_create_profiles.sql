
create table public.profiles (
    id uuid primary key
        references auth.users(id)
        on delete restrict,

    full_name text not null,

    role public.user_role not null,

    department text,

    designation text,

    phone text,

    avatar_path text,

    is_active boolean not null default true,

    created_at timestamptz not null default now(),

    updated_at timestamptz not null default now(),

    constraint profiles_full_name_not_empty
        check (char_length(btrim(full_name)) > 0)
);

comment on table public.profiles is
'Application profiles for authorized Project Managers and TET users.';

comment on column public.profiles.role is
'Application role assigned through controlled account provisioning.';

comment on column public.profiles.is_active is
'Inactive accounts must not receive application access.';

-- Deny application access until authorization
-- policies and approved functions are implemented.

alter table public.profiles
    enable row level security;

revoke all on table public.profiles
    from public, anon, authenticated;
