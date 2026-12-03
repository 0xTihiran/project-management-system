
create or replace function private.validate_custom_field_value_mutation(
    p_project_id uuid,
    p_activity_id uuid,
    p_definition_id uuid,
    p_value jsonb
)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare

    v_existing public.custom_field_values%rowtype;

begin

    -- Validate project, activity and field scope.

    perform private.validate_custom_field_target(
        p_project_id,
        p_activity_id,
        p_definition_id
    );


    -- Require an active field definition.

    perform private.require_custom_field_definition(
        p_project_id,
        p_definition_id,
        true
    );


    -- Reject SQL NULL and JSON null.
    -- Value removal requires a separate operation.

    if p_value is null
       or p_value = 'null'::jsonb then

        raise exception
            'Custom field value cannot be null'
            using errcode = '22023';

    end if;


    -- Retrieve any existing value.

    select v.*

    into v_existing

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id

      and v.activity_id
          is not distinct from p_activity_id;


    -- Protect permanently locked values.

    if found and v_existing.is_locked then

        if p_value
            is distinct from v_existing.field_value then

            raise exception
                'Saved planned date values are permanently locked'
                using errcode = '42501';

        end if;

    end if;


    -- Validate native JSONB type, required status,
    -- selectable options and attachment ownership.

    perform private.validate_custom_field_target_value(
        p_project_id,
        p_activity_id,
        p_definition_id,
        p_value
    );

end;
$$;



create or replace function private.build_custom_field_value_mutation_response(
    p_project_id uuid,
    p_activity_id uuid,
    p_definition_id uuid,
    p_created boolean,
    p_changed boolean
)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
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

    into strict v_value

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id

      and v.activity_id
          is not distinct from p_activity_id;


    return jsonb_build_object(

        'project_id',
            p_project_id,

        'activity_id',
            p_activity_id,

        'definition_id',
            p_definition_id,

        'value_id',
            v_value.id,

        'field_key',
            v_definition.field_key,

        'field_label',
            v_definition.field_label,

        'field_type',
            v_definition.field_type,

        'field_scope',
            v_definition.field_scope,

        'is_required',
            v_definition.is_required,

        'field_value',
            v_value.field_value,

        'has_value',
            true,

        'created',
            p_created,

        'changed',
            p_changed,

        'is_locked',
            v_value.is_locked,

        'locked_at',
            v_value.locked_at,

        'locked_by',
            v_value.locked_by,

        'created_at',
            v_value.created_at,

        'created_by',
            v_value.created_by,

        'updated_at',
            v_value.updated_at,

        'updated_by',
            v_value.updated_by,

        'value_snapshot_token',

            private.get_custom_field_value_snapshot(
                p_project_id,
                p_activity_id,
                p_definition_id
            ),

        'definition_snapshot_token',

            private.get_custom_field_definition_snapshot(
                p_project_id,
                p_definition_id
            )

    );

end;
$$;


create or replace function public.upsert_custom_field_value(
    p_project_id uuid,
    p_activity_id uuid,
    p_definition_id uuid,
    p_value jsonb,
    p_expected_snapshot_token text,
    p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare

    v_user_id uuid;

    v_existing public.custom_field_values%rowtype;

    v_current_token text;

    v_has_existing boolean;

    v_previous_reason text;

    v_reason text;

begin

    -- Authorize PM and serialize project mutations.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );


    -- Validate target and active definition.

    perform private.validate_custom_field_target(
        p_project_id,
        p_activity_id,
        p_definition_id
    );


    perform private.require_custom_field_definition(
        p_project_id,
        p_definition_id,
        true
    );


    -- Retrieve and lock the existing value, if present.

    select v.*

    into v_existing

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id

      and v.activity_id
          is not distinct from p_activity_id

    for update;


    v_has_existing := found;


    -- Validate optimistic concurrency.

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


    -- Validate mutation eligibility and typed value.

    perform private.validate_custom_field_value_mutation(
        p_project_id,
        p_activity_id,
        p_definition_id,
        p_value
    );


    -- Avoid unnecessary writes and audit entries.

    if v_has_existing

       and v_existing.field_value
           is not distinct from p_value

    then

        return private.build_custom_field_value_mutation_response(
            p_project_id,
            p_activity_id,
            p_definition_id,
            false,
            false
        );

    end if;


    -- Preserve the previous audit context.

    v_previous_reason :=
        private.get_audit_reason();


    v_reason := coalesce(

        nullif(btrim(p_reason), ''),

        case

            when v_has_existing then
                'Custom field value updated'

            else
                'Custom field value created'

        end

    );


    perform private.set_audit_reason(
        v_reason
    );


    -- Update existing value or create a new value.

    if v_has_existing then

        update public.custom_field_values

        set

            field_value = p_value,

            updated_by = v_user_id

        where id = v_existing.id;


    else

        insert into public.custom_field_values (

            project_id,

            activity_id,

            field_definition_id,

            field_value,

            created_by,

            updated_by

        )

        values (

            p_project_id,

            p_activity_id,

            p_definition_id,

            p_value,

            v_user_id,

            v_user_id

        );

    end if;


    -- Existing triggers handle:
    -- 1. Planned date locking
    -- 2. Timestamp management
    -- 3. Automatic Audit History


    -- Restore previous audit context.

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- Return saved value and refreshed tokens.

    return private.build_custom_field_value_mutation_response(
        p_project_id,
        p_activity_id,
        p_definition_id,
        not v_has_existing,
        true
    );

end;
$$;



revoke all on function
    private.validate_custom_field_value_mutation(
        uuid,
        uuid,
        uuid,
        jsonb
    )
from public, anon, authenticated;


revoke all on function
    private.build_custom_field_value_mutation_response(
        uuid,
        uuid,
        uuid,
        boolean,
        boolean
    )
from public, anon, authenticated;


revoke all on function
    public.upsert_custom_field_value(
        uuid,
        uuid,
        uuid,
        jsonb,
        text,
        text
    )
from public, anon, authenticated;


comment on function
    private.validate_custom_field_value_mutation(
        uuid, uuid, uuid, jsonb
    )
is 'Validates custom field mutations, native JSONB values, attachment ownership and immutable planned dates.';


comment on function
    private.build_custom_field_value_mutation_response(
        uuid, uuid, uuid, boolean, boolean
    )
is 'Returns saved custom field values, lock metadata, mutation outcome and refreshed concurrency tokens.';


comment on function
    public.upsert_custom_field_value(
        uuid, uuid, uuid, jsonb, text, text
    )
is 'Atomically creates or updates authorized custom field values with optimistic concurrency, typed validation and permanent Audit History.';


-- Verify that all required functions exist before
-- allowing this corrective migration to succeed.

do $$
declare
    v_signature text;
begin

    foreach v_signature in array array[

        'private.validate_custom_field_value_mutation(uuid,uuid,uuid,jsonb)',

        'private.build_custom_field_value_mutation_response(uuid,uuid,uuid,boolean,boolean)',

        'public.upsert_custom_field_value(uuid,uuid,uuid,jsonb,text,text)'

    ]
    loop

        if to_regprocedure(v_signature) is null then

            raise exception
                'Migration verification failed: Missing function %',
                v_signature;

        end if;

        if has_function_privilege(
            'authenticated',
            to_regprocedure(v_signature),
            'EXECUTE'
        )
        or has_function_privilege(
            'anon',
            to_regprocedure(v_signature),
            'EXECUTE'
        ) then

            raise exception
                'Migration verification failed: Unauthorized execution permission on %',
                v_signature;

        end if;

    end loop;

    raise notice
        'All three custom field mutation functions verified successfully';

end;
$$;
