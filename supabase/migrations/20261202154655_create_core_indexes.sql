
-- =========================================
-- Profiles
-- =========================================

create index profiles_active_role_idx
    on public.profiles (role)
    where is_active = true;

-- =========================================
-- Projects
-- =========================================

create index projects_manager_idx
    on public.projects (project_manager_id);

create index projects_active_status_idx
    on public.projects (status)
    where is_deleted = false;

create index projects_active_deadline_idx
    on public.projects (planned_completion_date)
    where is_deleted = false
      and status not in (
          'completed',
          'cancelled'
      );

create index projects_active_department_idx
    on public.projects (department)
    where is_deleted = false;

create index projects_active_updated_idx
    on public.projects (updated_at desc)
    where is_deleted = false;

create index projects_deleted_at_idx
    on public.projects (deleted_at desc)
    where is_deleted = true;

-- =========================================
-- Project members
-- =========================================

create index project_members_active_user_idx
    on public.project_members (
        user_id,
        project_id
    )
    where is_active = true;

-- =========================================
-- Activities
-- =========================================

create index activities_project_idx
    on public.activities (project_id);

create index activities_parent_fk_idx
    on public.activities (
        parent_id,
        project_id
    );

create index activities_active_tree_idx
    on public.activities (
        project_id,
        parent_id,
        sort_order,
        id
    )
    where is_deleted = false;

create index activities_active_status_idx
    on public.activities (
        project_id,
        status
    )
    where is_deleted = false;

create index activities_active_deadline_idx
    on public.activities (
        project_id,
        planned_completion_date
    )
    where is_deleted = false
      and status not in (
          'completed',
          'cancelled'
      );

create index activities_owner_idx
    on public.activities (owner_id);

create index activities_deleted_at_idx
    on public.activities (
        project_id,
        deleted_at desc
    )
    where is_deleted = true;
