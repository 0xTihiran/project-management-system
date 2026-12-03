
-- ============================================================
-- Database security foundation and privilege hardening
-- Deny-by-default application access.
-- ============================================================


-- 1. Restrict schema creation privileges.
--
-- Retain public schema usage for approved RPC access.
-- Application roles must not create database objects.

revoke create on schema public
from public, anon, authenticated;


grant usage on schema public
to anon, authenticated;


-- 2. Isolate the private schema.

revoke all on schema private
from public, anon, authenticated;


-- 3. Restrict direct access to protected application tables.
--
-- Explicit table names avoid modifying unrelated
-- Supabase-managed or extension-owned objects.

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

    public.audit_logs,

    public.project_reports

from public, anon, authenticated;


-- 4. Restrict private tables and sequences.

revoke all privileges
on all tables in schema private
from public, anon, authenticated;


revoke all privileges
on all sequences in schema private
from public, anon, authenticated;


-- 5. Restrict all internal function execution.

revoke execute
on all functions in schema private
from public, anon, authenticated;


-- 6. Restrict public security-definer functions.
--
-- Existing application RPCs remain unavailable until
-- the explicit execution allowlist is introduced.
--
-- Exclude extension-owned functions.

do $security$
declare

    v_function record;

begin

    for v_function in

        select

            n.nspname as schema_name,

            p.proname as function_name,

            pg_get_function_identity_arguments(
                p.oid
            ) as identity_arguments

        from pg_proc p

        join pg_namespace n
            on n.oid = p.pronamespace

        where n.nspname = 'public'

          and p.prokind = 'f'

          and p.prosecdef = true

          and not exists (

              select 1

              from pg_depend d

              where d.classid =
                  'pg_proc'::regclass

                and d.objid = p.oid

                and d.refclassid =
                    'pg_extension'::regclass

                and d.deptype = 'e'

          )

    loop

        execute format(

            'REVOKE EXECUTE ON FUNCTION %I.%I(%s)
             FROM PUBLIC, anon, authenticated',

            v_function.schema_name,

            v_function.function_name,

            v_function.identity_arguments

        );

    end loop;

end;
$security$;


-- 7. Ensure RLS remains enabled on every
-- protected application table.

alter table public.profiles
    enable row level security;

alter table public.projects
    enable row level security;

alter table public.project_members
    enable row level security;

alter table public.activities
    enable row level security;

alter table public.planned_baselines
    enable row level security;

alter table public.activity_dependencies
    enable row level security;

alter table public.project_reminder_settings
    enable row level security;

alter table public.notification_dismissals
    enable row level security;

alter table public.attachments
    enable row level security;

alter table public.custom_field_definitions
    enable row level security;

alter table public.custom_field_values
    enable row level security;

alter table public.user_preferences
    enable row level security;

alter table public.project_closure_details
    enable row level security;

alter table public.audit_logs
    enable row level security;

alter table public.project_reports
    enable row level security;


-- 8. Harden default privileges for future objects.
--
-- Default privileges apply to objects created by
-- the role executing these statements.
--
-- PostgreSQL grants PUBLIC function execution
-- globally by default. Remove that global default.

alter default privileges

    revoke execute on functions

    from public, anon, authenticated;


-- Remove schema-specific default function grants.

alter default privileges in schema public

    revoke execute on functions

    from public, anon, authenticated;


alter default privileges in schema private

    revoke execute on functions

    from public, anon, authenticated;


-- Remove global default table and sequence grants
-- for application roles.

alter default privileges

    revoke all on tables

    from public, anon, authenticated;


alter default privileges

    revoke all on sequences

    from public, anon, authenticated;


-- Remove schema-specific default table grants.

alter default privileges in schema public

    revoke all on tables

    from public, anon, authenticated;


alter default privileges in schema private

    revoke all on tables

    from public, anon, authenticated;


-- Remove schema-specific default sequence grants.

alter default privileges in schema public

    revoke all on sequences

    from public, anon, authenticated;


alter default privileges in schema private

    revoke all on sequences

    from public, anon, authenticated;


-- 9. Document the application security boundary.

comment on schema private is

    'Internal PMS database functions and supporting objects. Application roles have no direct schema access.';


comment on table public.planned_baselines is

    'Immutable original planned dates. Access is controlled through authorized application operations.';


comment on table public.audit_logs is

    'Append-only application Audit History. Direct application mutation is prohibited.';


comment on table public.project_reports is

    'Immutable completed project report snapshots. Access is controlled through authorized reporting RPCs.';
