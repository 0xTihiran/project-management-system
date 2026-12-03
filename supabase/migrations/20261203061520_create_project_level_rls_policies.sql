
-- ============================================================
-- Project-level row security and supporting table policies
-- RPC-first application access architecture.
-- ============================================================


-- 1. Verify the expected policy foundation.
--
-- Do not silently combine new policies with existing
-- permissive policies that might broaden access.

do $security$
begin

    if exists (

        select 1
        from pg_policies

        where schemaname = 'public'

          and tablename in (

              'profiles',
              'projects',
              'project_members',
              'activities',
              'planned_baselines',
              'activity_dependencies',
              'project_reminder_settings',
              'notification_dismissals',
              'attachments',
              'custom_field_definitions',
              'custom_field_values',
              'user_preferences',
              'project_closure_details',
              'project_reports',
              'audit_logs'

          )

    ) then

        raise exception
            'Unexpected existing application RLS policies. Review before continuing.';

    end if;

end;
$security$;


-- 2. Check whether the current user has an active profile.
--
-- Return false instead of raising an authorization error
-- during ordinary RLS row filtering.

create function private.rls_has_active_profile()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$

    select exists (

        select 1

        from public.profiles p

        where p.id = auth.uid()

          and p.is_active

    );

$function$;


-- 3. Check ordinary project visibility.

create function private.rls_can_read_project(
    p_project_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$

    select coalesce(

        private.can_access_project(p_project_id),

        false

    );

$function$;


-- 4. Check activity or project-level target visibility.
--
-- NULL activity ID represents a project-level record.
-- Non-NULL activity ID must belong to the same project
-- and must not be soft deleted.

create function private.rls_can_read_activity_target(
    p_project_id uuid,
    p_activity_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$

    select

        private.rls_can_read_project(p_project_id)

        and (

            p_activity_id is null

            or exists (

                select 1

                from public.activities a

                where a.id = p_activity_id

                  and a.project_id = p_project_id

                  and not a.is_deleted

            )

        );

$function$;


-- 5. Check custom field value visibility.
--
-- Validate the definition, scope and activity target.
-- Retired definitions remain preserved but are not
-- exposed through ordinary row access.

create function private.rls_can_read_custom_field_value(
    p_project_id uuid,
    p_activity_id uuid,
    p_definition_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$

    select

        private.rls_can_read_activity_target(

            p_project_id,

            p_activity_id

        )

        and exists (

            select 1

            from public.custom_field_definitions d

            where d.id = p_definition_id

              and d.project_id = p_project_id

              and d.is_active

              and (

                  d.field_scope::text = 'both'

                  or (

                      p_activity_id is null

                      and d.field_scope::text = 'project'

                  )

                  or (

                      p_activity_id is not null

                      and d.field_scope::text = 'activity'

                  )

              )

        );

$function$;


-- 6. Check completed project visibility.
--
-- Used by closure details and permanent report snapshots.

create function private.rls_can_read_completed_project(
    p_project_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$

    select

        private.rls_can_read_project(p_project_id)

        and exists (

            select 1

            from public.projects p

            where p.id = p_project_id

              and not p.is_deleted

              and p.status = 'completed'

        );

$function$;


-- 7. Restrict helper execution.
--
-- RLS policy evaluation requires EXECUTE permission
-- on the functions referenced by the policy.
--
-- Only these five boolean helpers receive that permission.
-- The private schema remains inaccessible to application
-- roles through ordinary named SQL function calls.

revoke all on function
    private.rls_has_active_profile()
from public, anon, authenticated;

revoke all on function
    private.rls_can_read_project(uuid)
from public, anon, authenticated;

revoke all on function
    private.rls_can_read_activity_target(uuid, uuid)
from public, anon, authenticated;

revoke all on function
    private.rls_can_read_custom_field_value(uuid, uuid, uuid)
from public, anon, authenticated;

revoke all on function
    private.rls_can_read_completed_project(uuid)
from public, anon, authenticated;


grant execute on function
    private.rls_has_active_profile()
to authenticated;

grant execute on function
    private.rls_can_read_project(uuid)
to authenticated;

grant execute on function
    private.rls_can_read_activity_target(uuid, uuid)
to authenticated;

grant execute on function
    private.rls_can_read_custom_field_value(uuid, uuid, uuid)
to authenticated;

grant execute on function
    private.rls_can_read_completed_project(uuid)
to authenticated;


-- Preserve private schema isolation.

revoke all on schema private
from public, anon, authenticated;


-- ============================================================
-- 8. User-specific read policies
-- ============================================================


create policy profiles_select_own_active

on public.profiles

for select

to authenticated

using (

    id = (select auth.uid())

    and is_active

);


create policy user_preferences_select_own

on public.user_preferences

for select

to authenticated

using (

    user_id = (select auth.uid())

    and (select private.rls_has_active_profile())

);


-- ============================================================
-- 9. Core project read policies
-- ============================================================


create policy projects_select_authorized

on public.projects

for select

to authenticated

using (

    not is_deleted

    and private.rls_can_read_project(id)

);


create policy project_members_select_authorized

on public.project_members

for select

to authenticated

using (

    is_active

    and private.rls_can_read_project(project_id)

);


create policy activities_select_authorized

on public.activities

for select

to authenticated

using (

    not is_deleted

    and private.rls_can_read_project(project_id)

);


-- ============================================================
-- 10. Planned baselines and activity dependencies
-- ============================================================


create policy planned_baselines_select_authorized

on public.planned_baselines

for select

to authenticated

using (

    private.rls_can_read_activity_target(

        project_id,

        activity_id

    )

);


create policy activity_dependencies_select_authorized

on public.activity_dependencies

for select

to authenticated

using (

    is_active

    and private.rls_can_read_activity_target(

        project_id,

        predecessor_id

    )

    and private.rls_can_read_activity_target(

        project_id,

        successor_id

    )

);


-- ============================================================
-- 11. Reminders and personal notification dismissals
-- ============================================================


create policy project_reminder_settings_select_authorized

on public.project_reminder_settings

for select

to authenticated

using (

    private.rls_can_read_project(project_id)

);


create policy notification_dismissals_select_own

on public.notification_dismissals

for select

to authenticated

using (

    user_id = (select auth.uid())

    and private.rls_can_read_project(project_id)

);


-- ============================================================
-- 12. Attachment metadata
-- ============================================================


create policy attachments_select_authorized

on public.attachments

for select

to authenticated

using (

    not is_deleted

    and private.rls_can_read_activity_target(

        project_id,

        activity_id

    )

);


-- ============================================================
-- 13. Custom field definitions and values
-- ============================================================


create policy custom_field_definitions_select_authorized

on public.custom_field_definitions

for select

to authenticated

using (

    is_active

    and private.rls_can_read_project(project_id)

);


create policy custom_field_values_select_authorized

on public.custom_field_values

for select

to authenticated

using (

    private.rls_can_read_custom_field_value(

        project_id,

        activity_id,

        field_definition_id

    )

);


-- ============================================================
-- 14. Completed project closure and report snapshots
-- ============================================================


create policy project_closure_details_select_authorized

on public.project_closure_details

for select

to authenticated

using (

    private.rls_can_read_completed_project(project_id)

);


create policy project_reports_select_authorized

on public.project_reports

for select

to authenticated

using (

    private.rls_can_read_completed_project(project_id)

);


-- ============================================================
-- 15. Audit History remains denied by default.
--
-- No SELECT or mutation policy is introduced for audit_logs.
-- Dedicated historical authorization follows in Step 4G.06.
-- ============================================================


-- ============================================================
-- 16. Preserve direct table privilege restrictions.
--
-- RLS policies do not independently grant table access.
-- All normal application access remains RPC-based.
-- ============================================================


revoke all privileges on table

    public.profiles,
    public.projects,
    public.project_members,
    public.activities,
    public.planned_baselines,
    public.activity_dependencies,
    public.project_reminder_settings,
    public.notification_dismissals,
    public.attachments,
    public.custom_field_definitions,
    public.custom_field_values,
    public.user_preferences,
    public.project_closure_details,
    public.project_reports,
    public.audit_logs

from public, anon, authenticated;


-- ============================================================
-- 17. Document the RLS security boundary.
-- ============================================================


comment on function private.rls_has_active_profile() is

    'RLS-only active profile check for the current authenticated identity.';


comment on function private.rls_can_read_project(uuid) is

    'RLS-only project visibility check using existing project authorization rules.';


comment on function private.rls_can_read_activity_target(uuid, uuid) is

    'RLS-only visibility check for project-level and nondeleted activity-level records.';


comment on function private.rls_can_read_custom_field_value(uuid, uuid, uuid) is

    'RLS-only custom field visibility check covering project access, active definition and field scope.';


comment on function private.rls_can_read_completed_project(uuid) is

    'RLS-only visibility check for completed project closure and report records.';


comment on policy projects_select_authorized
on public.projects is

    'Defense-in-depth project visibility. Direct application table access remains revoked.';


comment on policy project_reports_select_authorized
on public.project_reports is

    'Ordinary report visibility requires current access to the nondeleted completed project.';
