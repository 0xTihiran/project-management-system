
-- ============================================================
-- Optional custom field value removal
-- ============================================================


-- ============================================================
-- 1. Strengthen existing value protection trigger
-- ============================================================

create or replace function private.protect_custom_field_value()
returns trigger
language plpgsql
set search_path = ''
as $function$
declare
    v_field_type public.custom_field_type;
    v_field_scope public.custom_field_scope;
    v_is_active boolean;
    v_is_required boolean;
    v_date_text text;
    v_date date;
begin

    if tg_op = 'DELETE' then

        if old.is_locked then
            raise exception
                'Locked planned-date values cannot be deleted'
                using errcode = '42501';
        end if;

        select
            d.is_required,
            d.is_active
        into
            v_is_required,
            v_is_active
        from public.custom_field_definitions d
        where d.id = old.field_definition_id
          and d.project_id = old.project_id
        for update;

        if not found then
            raise exception
                'Custom field definition not found'
                using errcode = '23514';
        end if;

        if v_is_required then
            raise exception
                'Required custom field values cannot be removed'
                using errcode = '23514';
        end if;

        if not v_is_active then
            raise exception
                'Historical values of inactive fields cannot be removed'
                using errcode = '42501';
        end if;

        return old;

    end if;


    -- Preserve existing update protection.

    if tg_op = 'UPDATE' then

        if new.id is distinct from old.id
           or new.project_id
              is distinct from old.project_id
           or new.activity_id
              is distinct from old.activity_id
           or new.field_definition_id
              is distinct from old.field_definition_id
        then
            raise exception
                'Custom field value identity cannot change'
                using errcode = '23514';
        end if;

        if old.is_locked then
            raise exception
                'Saved custom planned date is permanently locked'
                using errcode = '42501';
        end if;

    end if;


    select
        d.field_type,
        d.field_scope,
        d.is_active
    into
        v_field_type,
        v_field_scope,
        v_is_active
    from public.custom_field_definitions d
    where d.id = new.field_definition_id
      and d.project_id = new.project_id
    for update;

    if not found or not v_is_active then
        raise exception
            'Active custom field definition required'
            using errcode = '23514';
    end if;


    if v_field_scope = 'project'
       and new.activity_id is not null
    then
        raise exception
            'Field is restricted to project records'
            using errcode = '23514';
    end if;

    if v_field_scope = 'activity'
       and new.activity_id is null
    then
        raise exception
            'Field is restricted to activity records'
            using errcode = '23514';
    end if;


    -- Preserve permanent planned-date locking.

    if v_field_type = 'planned_date' then

        if jsonb_typeof(new.field_value) <> 'string'
        then
            raise exception
                'Planned date must be a JSON string'
                using errcode = '23514';
        end if;

        v_date_text := new.field_value #>> '{}';

        if v_date_text !~
            '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
        then
            raise exception
                'Planned date must use YYYY-MM-DD format'
                using errcode = '23514';
        end if;

        v_date := v_date_text::date;

        new.is_locked := true;
        new.locked_at := clock_timestamp();
        new.locked_by := new.updated_by;

    else

        new.is_locked := false;
        new.locked_at := null;
        new.locked_by := null;

    end if;

    return new;

end;
$function$;


-- ============================================================
-- 2. Validate custom field value removal
-- ============================================================

create or replace function
private.validate_custom_field_value_removal(
    p_project_id uuid,
    p_activity_id uuid,
    p_definition_id uuid
)
returns void
language plpgsql
stable
set search_path = ''
as $function$
declare
    v_definition public.custom_field_definitions%rowtype;
    v_value public.custom_field_values%rowtype;
begin

    perform private.validate_custom_field_target(
        p_project_id,
        p_activity_id,
        p_definition_id
    );

    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            true
        );

    select v.*
    into v_value
    from public.custom_field_values v
    where v.project_id = p_project_id
      and v.field_definition_id = p_definition_id
      and v.activity_id
          is not distinct from p_activity_id;

    if found and v_value.is_locked then
        raise exception
            'Locked planned-date values cannot be removed'
            using errcode = '42501';
    end if;

    if v_definition.is_required then
        raise exception
            'Required custom field values cannot be removed'
            using errcode = '23514';
    end if;

end;
$function$;


-- ============================================================
-- 3. Build removal response
-- ============================================================

create or replace function
private.build_custom_field_value_removal_response(
    p_project_id uuid,
    p_activity_id uuid,
    p_definition_id uuid,
    p_removed boolean,
    p_removed_value_id uuid
)
returns jsonb
language plpgsql
stable
set search_path = ''
as $function$
declare
    v_response jsonb;
begin

    v_response :=
        private.build_custom_field_value_response(
            p_project_id,
            p_activity_id,
            p_definition_id,
            true
        );

    return v_response || jsonb_build_object(

        'removed', p_removed,

        'changed', p_removed,

        'removed_value_id', p_removed_value_id,

        'value_snapshot_token',
            v_response ->> 'snapshot_token',

        'definition_snapshot_token',
            private.get_custom_field_definition_snapshot(
                p_project_id,
                p_definition_id
            )

    );

end;
$function$;


-- ============================================================
-- 4. Atomic optional value removal RPC
-- ============================================================

create or replace function public.remove_custom_field_value(
    p_project_id uuid,
    p_activity_id uuid,
    p_definition_id uuid,
    p_expected_snapshot_token text,
    p_reason text
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare
    v_user_id uuid;
    v_value public.custom_field_values%rowtype;
    v_has_value boolean;
    v_reason text;
    v_previous_reason text;
    v_current_token text;
    v_deleted_count integer;
begin

    -- Authorize PM and acquire project transaction lock.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );


    -- Require an explicit removal reason.

    v_reason :=
        private.require_deletion_reason(
            p_reason
        );


    -- Validate the target and active definition.

    perform private.validate_custom_field_target(
        p_project_id,
        p_activity_id,
        p_definition_id
    );


    -- Lock the current value when present.

    select v.*
    into v_value
    from public.custom_field_values v
    where v.project_id = p_project_id
      and v.field_definition_id = p_definition_id
      and v.activity_id
          is not distinct from p_activity_id
    for update;

    v_has_value := found;


    -- Reject stale removal requests.

    v_current_token :=
        private.get_custom_field_value_snapshot(
            p_project_id,
            p_activity_id,
            p_definition_id
        );

    perform private.validate_custom_field_snapshot(
        v_current_token,
        p_expected_snapshot_token
    );


    -- Enforce removal eligibility.

    perform private.validate_custom_field_value_removal(
        p_project_id,
        p_activity_id,
        p_definition_id
    );


    -- Empty optional field: return without mutation or audit.

    if not v_has_value then

        return
            private.build_custom_field_value_removal_response(
                p_project_id,
                p_activity_id,
                p_definition_id,
                false,
                null
            );

    end if;


    -- Preserve the previous transaction audit context.

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(
        v_reason
    );


    -- Remove only the saved value.
    -- Existing triggers enforce protection and write Audit History.
    -- The field definition and attachment remain unchanged.

    delete from public.custom_field_values
    where id = v_value.id
      and project_id = p_project_id
      and field_definition_id = p_definition_id
      and activity_id
          is not distinct from p_activity_id;

    get diagnostics v_deleted_count = row_count;

    if v_deleted_count <> 1 then
        raise exception
            'Custom field value removal did not affect exactly one record'
            using errcode = '40001';
    end if;


    -- Restore transaction audit context.

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- Return the empty field and refreshed snapshots.

    return
        private.build_custom_field_value_removal_response(
            p_project_id,
            p_activity_id,
            p_definition_id,
            true,
            v_value.id
        );

end;
$function$;


-- ============================================================
-- 5. Security restrictions
-- ============================================================

revoke all on function
    private.protect_custom_field_value()
from public, anon, authenticated;

revoke all on function
    private.validate_custom_field_value_removal(
        uuid, uuid, uuid
    )
from public, anon, authenticated;

revoke all on function
    private.build_custom_field_value_removal_response(
        uuid, uuid, uuid, boolean, uuid
    )
from public, anon, authenticated;

revoke all on function
    public.remove_custom_field_value(
        uuid, uuid, uuid, text, text
    )
from public, anon, authenticated;


-- ============================================================
-- 6. Migration installation assertions
-- ============================================================

do $verify$
begin

    if to_regprocedure(
        'private.validate_custom_field_value_removal(uuid,uuid,uuid)'
    ) is null then
        raise exception
            'Removal validation helper was not installed';
    end if;

    if to_regprocedure(
        'private.build_custom_field_value_removal_response(uuid,uuid,uuid,boolean,uuid)'
    ) is null then
        raise exception
            'Removal response helper was not installed';
    end if;

    if to_regprocedure(
        'public.remove_custom_field_value(uuid,uuid,uuid,text,text)'
    ) is null then
        raise exception
            'Removal RPC was not installed';
    end if;

    if has_function_privilege(
        'anon',
        'public.remove_custom_field_value(uuid,uuid,uuid,text,text)',
        'EXECUTE'
    ) or has_function_privilege(
        'authenticated',
        'public.remove_custom_field_value(uuid,uuid,uuid,text,text)',
        'EXECUTE'
    ) then
        raise exception
            'Removal RPC has premature execution grants';
    end if;

    raise notice
        'Custom field value removal functions installed successfully';

end;
$verify$;
