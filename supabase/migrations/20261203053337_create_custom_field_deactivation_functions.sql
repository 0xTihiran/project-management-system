
-- ============================================================
-- Custom field deactivation
-- Preserve historical values, revisions and Audit History.
-- ============================================================


create function public.deactivate_custom_field_definition(
    p_project_id uuid,
    p_definition_id uuid,
    p_expected_snapshot_token text,
    p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;

    v_definition public.custom_field_definitions;

    v_reason text;
    v_previous_reason text;
    v_current_token text;

    v_preserved_values bigint;

begin

    -- Authorize and serialize the project mutation.

    v_user_id :=
        private.begin_project_mutation(p_project_id);


    -- Require a meaningful deactivation reason.

    v_reason :=
        private.require_deletion_reason(p_reason);


    -- Resolve the active field definition.

    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            true
        );


    select d.*
    into strict v_definition
    from public.custom_field_definitions d
    where d.id = p_definition_id
      and d.project_id = p_project_id
    for update;


    -- Validate optimistic concurrency snapshot.

    v_current_token :=
        private.get_custom_field_definition_snapshot(
            p_project_id,
            p_definition_id
        );

    perform private.validate_custom_field_snapshot(
        v_current_token,
        p_expected_snapshot_token
    );


    -- Locked planned dates must remain protected.

    if exists (

        select 1
        from public.custom_field_values v
        where v.project_id = p_project_id
          and v.field_definition_id = p_definition_id
          and v.is_locked = true

    ) then

        raise exception
            using
                errcode = '42501',
                message =
                    'A custom field containing locked values cannot be deactivated';

    end if;


    -- Count historical values that will remain preserved.

    select count(*)
    into v_preserved_values
    from public.custom_field_values v
    where v.project_id = p_project_id
      and v.field_definition_id = p_definition_id;


    -- Preserve existing transaction audit context.

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(v_reason);


    -- Deactivate the definition without deleting its values.

    update public.custom_field_definitions
    set
        is_active = false,
        updated_by = v_user_id
    where id = p_definition_id
      and project_id = p_project_id
    returning *
    into strict v_definition;


    -- Restore previous audit context.

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- Return the updated definition and fresh snapshots.

    return jsonb_build_object(

        'project_id',
            p_project_id,

        'definition_id',
            p_definition_id,

        'definition',
            to_jsonb(v_definition),

        'deactivated',
            true,

        'changed',
            true,

        'preserved_value_count',
            v_preserved_values,

        'definition_snapshot_token',
            private.get_custom_field_definition_snapshot(
                p_project_id,
                p_definition_id
            ),

        'creation_snapshot_token',
            private.get_custom_field_creation_snapshot(
                p_project_id
            )

    );

end;
$function$;


-- Keep RPC access restricted until Phase 04G.

revoke all on function
    public.deactivate_custom_field_definition(
        uuid,
        uuid,
        text,
        text
    )
from public, anon, authenticated;
