
create function private.validate_custom_field_definition_update_fields(
    p_changes jsonb
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
    v_key text;
    v_value jsonb;
begin

    perform private.require_json_object(
        p_changes,
        'Custom field definition changes'
    );


    for v_key, v_value in

        select key, value
        from jsonb_each(p_changes)

    loop

        -- Permanently protected field identity.

        if v_key in (
            'id',
            'project_id',
            'field_key',
            'created_by',
            'created_at'
        ) then

            raise exception
                'Custom field property "%" is immutable',
                v_key
                using errcode = '23514';

        end if;


        -- Deactivation has a separate workflow.

        if v_key = 'is_active' then

            raise exception
                'Use the dedicated custom field deactivation workflow'
                using errcode = '22023';

        end if;


        -- Validate supported properties.

        case v_key

            when 'field_label',
                 'field_type',
                 'field_scope'
            then

                if jsonb_typeof(v_value)
                    is distinct from 'string' then

                    raise exception
                        'Property "%" must be a string',
                        v_key
                        using errcode = '22023';

                end if;


            when 'description' then

                if jsonb_typeof(v_value)
                    not in ('string', 'null') then

                    raise exception
                        'Description must be text or null'
                        using errcode = '22023';

                end if;


            when 'is_required' then

                if jsonb_typeof(v_value)
                    is distinct from 'boolean' then

                    raise exception
                        'Required status must be a boolean'
                        using errcode = '22023';

                end if;


            when 'options' then

                perform private.require_json_array(
                    v_value,
                    'Custom field options'
                );


            when 'sort_order' then

                if jsonb_typeof(v_value)
                    is distinct from 'number' then

                    raise exception
                        'Sort order must be an integer'
                        using errcode = '22023';

                end if;

                if (v_value #>> '{}')::numeric < 0

                   or (v_value #>> '{}')::numeric
                       > 2147483647

                   or trunc(
                       (v_value #>> '{}')::numeric
                   ) <> (v_value #>> '{}')::numeric

                then

                    raise exception
                        'Sort order must be a non-negative integer'
                        using errcode = '22023';

                end if;


            else

                raise exception
                    'Unsupported custom field property: %',
                    v_key
                    using errcode = '22023';

        end case;

    end loop;

end;
$$;


create function private.validate_custom_field_option_compatibility(
    p_project_id uuid,
    p_definition_id uuid,
    p_field_type public.custom_field_type,
    p_options jsonb
)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
    v_value record;
begin

    perform private.validate_custom_field_options(
        p_field_type,
        p_options
    );


    if p_field_type not in (
        'select',
        'multi_select'
    ) then

        return;

    end if;


    for v_value in

        select
            v.id,
            v.activity_id,
            v.field_value

        from public.custom_field_values v

        where v.project_id = p_project_id

          and v.field_definition_id =
              p_definition_id

        order by v.id

    loop

        begin

            perform private.validate_custom_field_input(
                p_field_type,
                v_value.field_value,
                p_options
            );

        exception

            when invalid_parameter_value then

                raise exception
                    'Proposed options invalidate an existing custom field value'

                    using
                        errcode = '22023',

                        detail = format(
                            'Existing value ID: %s',
                            v_value.id
                        ),

                        hint =
                            'Retain all options referenced by existing and historical values.';

        end;

    end loop;

end;
$$;


create function private.validate_custom_field_definition_transition(
    p_existing public.custom_field_definitions,
    p_updated public.custom_field_definitions
)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
    v_has_values boolean;
    v_has_locked_values boolean;
begin

    -- Validate immutable definition identity.

    if p_updated.id
        is distinct from p_existing.id

       or p_updated.project_id
        is distinct from p_existing.project_id

       or p_updated.field_key
        is distinct from p_existing.field_key

       or p_updated.created_by
        is distinct from p_existing.created_by

       or p_updated.created_at
        is distinct from p_existing.created_at

    then

        raise exception
            'Custom field definition identity cannot change'
            using errcode = '23514';

    end if;


    if not p_existing.is_active then

        raise exception
            'Inactive custom field definitions cannot be edited'
            using errcode = '22023';

    end if;


    if p_updated.is_active
        is distinct from p_existing.is_active then

        raise exception
            'Use the dedicated field deactivation workflow'
            using errcode = '22023';

    end if;


    -- Validate required configuration properties.

    if p_updated.field_type is null

       or p_updated.field_scope is null

       or p_updated.is_required is null

       or p_updated.sort_order is null

       or p_updated.sort_order < 0

    then

        raise exception
            'Invalid custom field configuration'
            using errcode = '22023';

    end if;


    perform private.require_record_name(
        p_updated.field_label
    );


    if p_updated.field_label
        !~ '[^[:space:]]' then

        raise exception
            'Field label cannot contain only whitespace'
            using errcode = '22023';

    end if;


    if length(p_updated.description) > 10000 then

        raise exception
            'Field description cannot exceed 10000 characters'
            using errcode = '22023';

    end if;


    -- Include all stored values, including historical values.

    select

        exists (
            select 1
            from public.custom_field_values v
            where v.field_definition_id =
                p_existing.id
        ),

        exists (
            select 1
            from public.custom_field_values v
            where v.field_definition_id =
                p_existing.id
              and v.is_locked
        )

    into
        v_has_values,
        v_has_locked_values;


    -- Preserve existing planned-date protections.

    if v_has_locked_values

       and (

           p_updated.field_type
               is distinct from p_existing.field_type

           or p_updated.field_scope
               is distinct from p_existing.field_scope

       )

    then

        raise exception
            'Cannot change the type or scope of a locked planned-date field'
            using errcode = '42501';

    end if;


    -- Ordinary fields containing values also have
    -- protected types and scopes.

    if v_has_values

       and (

           p_updated.field_type
               is distinct from p_existing.field_type

           or p_updated.field_scope
               is distinct from p_existing.field_scope

       )

    then

        raise exception
            'Cannot change the type or scope of a field containing values'
            using errcode = '23514';

    end if;


    -- Validate changed option configurations.

    if p_updated.options
        is distinct from p_existing.options

       or p_updated.field_type
        is distinct from p_existing.field_type

    then

        perform private.validate_custom_field_option_compatibility(
            p_existing.project_id,
            p_existing.id,
            p_updated.field_type,
            p_updated.options
        );

    end if;

end;
$$;


create or replace function private.protect_custom_field_definition()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
    v_has_values boolean;
    v_has_locked_values boolean;
begin

    -- Definitions must be retained permanently.
    -- Use soft deactivation instead of physical deletion.

    if tg_op = 'DELETE' then

        raise exception
            'Custom field definitions cannot be permanently deleted'
            using errcode = '42501';

    end if;


    -- Preserve immutable identity and creation metadata.

    if new.id is distinct from old.id

       or new.project_id
           is distinct from old.project_id

       or new.field_key
           is distinct from old.field_key

       or new.created_by
           is distinct from old.created_by

       or new.created_at
           is distinct from old.created_at

    then

        raise exception
            'Custom field definition identity cannot change'
            using errcode = '23514';

    end if;


    select

        exists (

            select 1
            from public.custom_field_values v
            where v.field_definition_id = old.id

        ),

        exists (

            select 1
            from public.custom_field_values v
            where v.field_definition_id = old.id
              and v.is_locked = true

        )

    into
        v_has_values,
        v_has_locked_values;


    -- Preserve immutable planned-date definitions.

    if v_has_locked_values then

        if new.field_type
            is distinct from old.field_type

           or new.field_scope
            is distinct from old.field_scope

           or new.is_active
            is distinct from old.is_active

        then

            raise exception
                'Cannot change the identity or availability of a locked planned-date field'
                using errcode = '42501';

        end if;

    end if;


    -- Protect ordinary populated field definitions.

    if v_has_values

       and (

           new.field_type
               is distinct from old.field_type

           or new.field_scope
               is distinct from old.field_scope

       )

    then

        raise exception
            'Cannot change the type or scope of a field containing values'
            using errcode = '23514';

    end if;


    -- Prevent incompatible option changes.

    if new.options
        is distinct from old.options

       or new.field_type
        is distinct from old.field_type

    then

        perform private.validate_custom_field_option_compatibility(
            old.project_id,
            old.id,
            new.field_type,
            new.options
        );

    end if;


    return new;

end;
$$;


create function public.update_custom_field_definition(
    p_project_id uuid,
    p_definition_id uuid,
    p_changes jsonb,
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

    v_existing public.custom_field_definitions%rowtype;
    v_updated public.custom_field_definitions%rowtype;

    v_current_token text;
    v_previous_reason text;
    v_reason text;

    v_changed boolean := false;
begin

    -- Authorize and serialize project mutations.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );


    perform private.require_custom_field_definition(
        p_project_id,
        p_definition_id,
        true
    );


    select d.*

    into strict v_existing

    from public.custom_field_definitions d

    where d.project_id = p_project_id
      and d.id = p_definition_id

    for update;


    -- Optimistic concurrency protection.

    v_current_token :=
        private.get_custom_field_definition_snapshot(
            p_project_id,
            p_definition_id
        );


    perform private.validate_custom_field_snapshot(
        v_current_token,
        p_expected_snapshot_token
    );


    perform private.validate_custom_field_definition_update_fields(
        p_changes
    );


    -- Preserve properties not included in the request.

    v_updated := v_existing;


    if p_changes ? 'field_label' then

        v_updated.field_label :=
            private.require_record_name(
                p_changes ->> 'field_label'
            );

    end if;


    if p_changes ? 'description' then

        v_updated.description :=
            p_changes ->> 'description';

    end if;


    begin

        if p_changes ? 'field_type' then

            v_updated.field_type :=
                (p_changes ->> 'field_type')
                    ::public.custom_field_type;

        end if;


        if p_changes ? 'field_scope' then

            v_updated.field_scope :=
                (p_changes ->> 'field_scope')
                    ::public.custom_field_scope;

        end if;

    exception

        when invalid_text_representation then

            raise exception
                'Unsupported custom field type or scope'
                using errcode = '22023';

    end;


    if p_changes ? 'is_required' then

        v_updated.is_required :=
            (p_changes ->> 'is_required')::boolean;

    end if;


    if p_changes ? 'options' then

        v_updated.options :=
            p_changes -> 'options';

    end if;


    if p_changes ? 'sort_order' then

        v_updated.sort_order :=
            ((p_changes ->> 'sort_order')::numeric)
                ::integer;

    end if;


    -- Validate the proposed definition.

    perform private.validate_custom_field_definition_transition(
        v_existing,
        v_updated
    );


    -- Avoid unnecessary updates and audit entries.

    v_changed :=

        cardinality(

            private.get_changed_fields(
                to_jsonb(v_existing),
                to_jsonb(v_updated)
            )

        ) > 0;


    if not v_changed then

        return jsonb_build_object(

            'project_id', p_project_id,

            'definition_id', p_definition_id,

            'definition', to_jsonb(v_existing),

            'changed', false,

            'definition_snapshot_token',
                v_current_token,

            'creation_snapshot_token',

                private.get_custom_field_creation_snapshot(
                    p_project_id
                )

        );

    end if;


    -- Preserve transaction-local audit context.

    v_previous_reason :=
        private.get_audit_reason();


    v_reason := coalesce(

        nullif(btrim(p_reason), ''),

        'Custom field definition updated'

    );


    perform private.set_audit_reason(
        v_reason
    );


    -- Apply only explicitly permitted properties.

    update public.custom_field_definitions

    set

        field_label =
            v_updated.field_label,

        description =
            v_updated.description,

        field_type =
            v_updated.field_type,

        field_scope =
            v_updated.field_scope,

        is_required =
            v_updated.is_required,

        options =
            v_updated.options,

        sort_order =
            v_updated.sort_order,

        updated_by =
            v_user_id

    where project_id = p_project_id
      and id = p_definition_id

    returning *
    into v_updated;


    -- Validate the resulting required-field configuration.
    -- Any failure rolls back the definition update and audit.

    if v_updated.is_required then

        perform private.validate_required_custom_fields(
            p_project_id,
            p_definition_id
        );

    end if;


    perform private.set_audit_reason(
        v_previous_reason
    );


    return jsonb_build_object(

        'project_id', p_project_id,

        'definition_id', p_definition_id,

        'definition', to_jsonb(v_updated),

        'changed', true,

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
$$;

revoke all on function
    private.validate_custom_field_definition_update_fields(
        jsonb
    )
from public, anon, authenticated;


revoke all on function
    private.validate_custom_field_option_compatibility(
        uuid,
        uuid,
        public.custom_field_type,
        jsonb
    )
from public, anon, authenticated;


revoke all on function
    private.validate_custom_field_definition_transition(
        public.custom_field_definitions,
        public.custom_field_definitions
    )
from public, anon, authenticated;


revoke all on function
    private.protect_custom_field_definition()
from public, anon, authenticated;


revoke all on function
    public.update_custom_field_definition(
        uuid, uuid, jsonb, text, text
    )
from public, anon, authenticated;


comment on function
    private.validate_custom_field_definition_update_fields(jsonb)
is 'Validates editable custom field definition properties and rejects protected properties.';


comment on function
    private.validate_custom_field_option_compatibility(
        uuid, uuid, public.custom_field_type, jsonb
    )
is 'Ensures proposed selectable options remain compatible with existing and historical custom field values.';


comment on function
    private.protect_custom_field_definition()
is 'Protects permanent field identity, historical definitions, populated field types and scopes, selectable options and immutable planned dates.';


comment on function
    public.update_custom_field_definition(
        uuid, uuid, jsonb, text, text
    )
is 'Atomically updates authorized custom field definitions with optimistic concurrency, required-field validation and permanent Audit History.';