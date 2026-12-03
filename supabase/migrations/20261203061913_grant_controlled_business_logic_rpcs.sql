
-- ============================================================
-- Controlled business logic RPC execution grants
--
-- Application roles are enforced inside existing RPCs.
-- Direct application table access remains prohibited.
-- ============================================================


-- ============================================================
-- 1. Explicit business logic execution allowlist
-- ============================================================

do $permissions$
declare

    v_signature text;

    v_function regprocedure;

    v_is_security_definer boolean;

    v_volatility "char";

    v_config text[];

    v_granted_count integer := 0;

begin

    foreach v_signature in array array[

        -- Project management.

        'public.create_project(jsonb)',

        'public.update_project(uuid,jsonb,timestamptz,text)',


        -- Activity creation, modification and hierarchy.

        'public.create_activities(uuid,uuid,jsonb,text)',

        'public.update_activity(uuid,uuid,jsonb,timestamptz,text)',

        'public.move_activity(uuid,uuid,uuid,integer,timestamptz,uuid[],uuid[],text)',


        -- Controlled deletion.
        -- Only snapshot-protected deletion signatures.

        'public.preview_deletion(uuid,uuid)',

        'public.delete_activity(uuid,uuid,timestamptz,text,text)',

        'public.delete_project(uuid,timestamptz,text,text)',


        -- Project team management.

        'public.assign_project_member(uuid,uuid,text,text)',

        'public.remove_project_member(uuid,uuid,text,text)',


        -- Custom field management.

        'public.create_custom_field_definition(uuid,jsonb,jsonb,text,text)',

        'public.update_custom_field_definition(uuid,uuid,jsonb,text,text)',

        'public.upsert_custom_field_value(uuid,uuid,uuid,jsonb,text,text)',

        'public.remove_custom_field_value(uuid,uuid,uuid,text,text)',

        'public.deactivate_custom_field_definition(uuid,uuid,text,text)',


        -- Project reminder configuration.

        'public.update_project_reminder_settings(uuid,boolean,integer,boolean,boolean,boolean,timestamptz,text)',


        -- Personal notification state.

        'public.dismiss_deadline_notification(uuid,public.notification_type,date)',


        -- Project completion and closure.

        'public.complete_project(uuid,date,jsonb,text,text)',

        'public.update_project_closure_details(uuid,jsonb,timestamptz,text)',


        -- Immutable completed project reports.

        'public.generate_completed_project_report(uuid,text,text)'

    ]

    loop

        -- Resolve the exact approved signature.

        v_function := to_regprocedure(v_signature);


        if v_function is null then

            raise exception

                'Required business logic RPC missing: %',

                v_signature;

        end if;


        -- Verify the expected security configuration.

        select

            p.prosecdef,

            p.provolatile,

            p.proconfig

        into strict

            v_is_security_definer,

            v_volatility,

            v_config

        from pg_proc p

        where p.oid = v_function;


        if not v_is_security_definer then

            raise exception

                'RPC is not SECURITY DEFINER: %',

                v_signature;

        end if;


        if not exists (

            select 1

            from unnest(

                coalesce(v_config, array[]::text[])

            ) as config(setting)

            where config.setting in (

                'search_path=""',

                'search_path='

            )

        ) then

            raise exception

                'RPC does not have an empty search_path: %',

                v_signature;

        end if;


        -- Mutation functions must be VOLATILE.
        -- Deletion preview is also expected to be
        -- VOLATILE because it acquires a mutation lock.

        if v_volatility <> 'v' then

            raise exception

                'Unexpected RPC volatility: %',

                v_signature;

        end if;


        -- Remove any inherited default execution grant
        -- from PUBLIC and explicitly restrict anon.

        execute format(

            'REVOKE ALL ON FUNCTION %s
             FROM PUBLIC, anon, authenticated',

            v_function

        );


        -- Activate the approved RPC.

        execute format(

            'GRANT EXECUTE ON FUNCTION %s
             TO authenticated',

            v_function

        );


        v_granted_count := v_granted_count + 1;

    end loop;


    if v_granted_count <> 20 then

        raise exception

            'Expected 20 business logic RPC grants, found %',

            v_granted_count;

    end if;


    raise notice

        'Activated % approved business logic RPCs',

        v_granted_count;

end;
$permissions$;


-- ============================================================
-- 2. Protect legacy deletion overloads
--
-- Only deletion functions requiring snapshot tokens
-- may be executed by application users.
-- ============================================================

do $legacy$
declare

    v_function regprocedure;

begin

    for v_function in

        select p.oid::regprocedure

        from pg_proc p

        join pg_namespace n

            on n.oid = p.pronamespace

        where n.nspname = 'public'

          and p.prokind = 'f'

          and p.proname in (

              'delete_project',

              'delete_activity'

          )

          and p.oid not in (

              'public.delete_project(uuid,timestamptz,text,text)'
                  ::regprocedure,

              'public.delete_activity(uuid,uuid,timestamptz,text,text)'
                  ::regprocedure

          )

    loop

        execute format(

            'REVOKE ALL ON FUNCTION %s
             FROM PUBLIC, anon, authenticated',

            v_function

        );


        raise notice

            'Protected legacy deletion overload: %',

            v_function;

    end loop;

end;
$legacy$;


-- ============================================================
-- 3. Preserve deferred Audit History access
-- ============================================================

revoke all on function

    public.get_project_report_audit(uuid)

from public, anon, authenticated;


-- ============================================================
-- 4. Preserve direct application table restrictions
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
-- 5. Preserve private schema isolation
--
-- Do not revoke the five approved RLS boolean helper
-- execution permissions introduced in Migration 66.
-- ============================================================

revoke all on schema private

from public, anon, authenticated;


-- ============================================================
-- 6. Verify the final security boundary
-- ============================================================

do $security$
declare

    v_rpc_count integer;

begin

    -- Confirm the total authenticated public RPC count.
    --
    -- Migration 65: 7 account RPCs
    -- Migration 67: 22 read RPCs
    -- Migration 68: 20 business logic RPCs
    --
    -- Total: 49 approved RPCs.

    select count(*)

    into v_rpc_count

    from pg_proc p

    join pg_namespace n

        on n.oid = p.pronamespace

    where n.nspname = 'public'

      and p.prokind = 'f'

      and p.prosecdef

      and not exists (

          select 1

          from pg_depend d

          where d.classid = 'pg_proc'::regclass

            and d.objid = p.oid

            and d.refclassid = 'pg_extension'::regclass

            and d.deptype = 'e'

      )

      and has_function_privilege(

          'authenticated',

          p.oid,

          'EXECUTE'

      );


    if v_rpc_count <> 49 then

        raise exception

            'Expected 49 authenticated public RPCs, found %',

            v_rpc_count;

    end if;


    -- Anonymous application RPC access must remain denied.

    if exists (

        select 1

        from pg_proc p

        join pg_namespace n

            on n.oid = p.pronamespace

        where n.nspname = 'public'

          and p.prokind = 'f'

          and p.prosecdef

          and not exists (

              select 1

              from pg_depend d

              where d.classid = 'pg_proc'::regclass

                and d.objid = p.oid

                and d.refclassid = 'pg_extension'::regclass

                and d.deptype = 'e'

          )

          and has_function_privilege(

              'anon',

              p.oid,

              'EXECUTE'

          )

    ) then

        raise exception

            'Unexpected anonymous RPC execution privilege';

    end if;


    -- No direct application table privileges.

    if exists (

        select 1

        from pg_class c

        join pg_namespace n

            on n.oid = c.relnamespace

        cross join (

            values ('anon'), ('authenticated')

        ) r(role_name)

        where n.nspname = 'public'

          and c.relkind = 'r'

          and (

              has_table_privilege(

                  r.role_name,

                  c.oid,

                  'SELECT, INSERT, UPDATE, DELETE,
                   TRUNCATE, REFERENCES, TRIGGER'

              )

              or has_any_column_privilege(

                  r.role_name,

                  c.oid,

                  'SELECT, INSERT, UPDATE, REFERENCES'

              )

          )

    ) then

        raise exception

            'Unexpected direct application table privilege';

    end if;


    -- Private schema must remain inaccessible.

    if has_schema_privilege(

        'authenticated',

        'private',

        'USAGE'

    )

    or has_schema_privilege(

        'anon',

        'private',

        'USAGE'

    )

    then

        raise exception

            'Unexpected private schema access';

    end if;


    -- Legacy deletion functions must remain inaccessible.

    if exists (

        select 1

        from pg_proc p

        join pg_namespace n

            on n.oid = p.pronamespace

        where n.nspname = 'public'

          and p.proname in (

              'delete_project',

              'delete_activity'

          )

          and p.oid not in (

              'public.delete_project(uuid,timestamptz,text,text)'
                  ::regprocedure,

              'public.delete_activity(uuid,uuid,timestamptz,text,text)'
                  ::regprocedure

          )

          and has_function_privilege(

              'authenticated',

              p.oid,

              'EXECUTE'

          )

    ) then

        raise exception

            'Legacy deletion RPC remains executable';

    end if;


    raise notice

        'Business logic authorization configured successfully';

    raise notice

        'Total authenticated public RPCs: %',

        v_rpc_count;

end;
$security$;
