
create schema if not exists private;

revoke all on schema private
    from public, anon, authenticated;

-- Return the current active user's application role.

create function private.current_user_role()
returns public.user_role
language sql
stable
security definer
set search_path = ''
as $$
    select p.role
    from public.profiles p
    where p.id = auth.uid()
      and p.is_active = true;
$$;

-- Determine whether the current user is an active PM.

create function private.is_project_manager()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select coalesce(
        private.current_user_role()
            = 'project_manager'::public.user_role,
        false
    );
$$;

-- Determine whether the current user can view
-- an active project.

create function private.can_access_project(
    p_project_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.projects pr
        join public.profiles pf
            on pf.id = auth.uid()
        where pr.id = p_project_id
          and pr.is_deleted = false
          and pf.is_active = true
          and (
              pr.project_manager_id = pf.id
              or exists (
                  select 1
                  from public.project_members pm
                  where pm.project_id = pr.id
                    and pm.user_id = pf.id
                    and pm.is_active = true
              )
          )
    );
$$;

-- Determine whether the current user can manage
-- an active project.

create function private.can_manage_project(
    p_project_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select
        private.is_project_manager()
        and private.can_access_project(
            p_project_id
        );
$$;

-- Require an active authenticated profile.

create function private.require_active_user()
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := auth.uid();
begin
    if v_user_id is null then
        raise exception 'Authentication required'
            using errcode = '42501';
    end if;

    if not exists (
        select 1
        from public.profiles
        where id = v_user_id
          and is_active = true
    ) then
        raise exception 'Active user profile required'
            using errcode = '42501';
    end if;

    return v_user_id;
end;
$$;

-- Require project management permission.

create function private.require_project_manager(
    p_project_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid;
begin
    v_user_id :=
        private.require_active_user();

    if not private.can_manage_project(
        p_project_id
    ) then
        raise exception
            'Project management permission denied'
            using errcode = '42501';
    end if;

    return v_user_id;
end;
$$;

revoke all on all functions in schema private
    from public, anon, authenticated;

alter default privileges in schema private
    revoke execute on functions from public;
