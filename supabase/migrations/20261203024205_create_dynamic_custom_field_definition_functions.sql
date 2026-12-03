
create function private.get_custom_field_creation_snapshot(
    p_project_id uuid
)
returns text
language plpgsql
stable
set search_path = ''
as $$
declare
    v_definitions jsonb;
    v_activities jsonb;
    v_snapshot jsonb;
begin

    perform private.require_active_project(
        p_project_id
    );

    select coalesce(
        jsonb_agg(
            to_jsonb(d)
            order by d.id
        ),
        '[]'::jsonb
    )
    into v_definitions
    from public.custom_field_definitions d
    where d.project_id = p_project_id;


    select coalesce(
        jsonb_agg(
            a.id
            order by a.id
        ),
        '[]'::jsonb
    )
    into v_activities
    from public.activities a
    where a.project_id = p_project_id
      and a.is_deleted = false;


    v_snapshot := jsonb_build_object(
        'project_id', p_project_id,
        'definitions', v_definitions,
        'activities', v_activities
    );


    return encode(
        sha256(
            convert_to(
                v_snapshot::text,
                'UTF8'
            )
        ),
        'hex'
    );

end;
$$;


create function private.validate_custom_field_creation_payload(
    p_definition jsonb
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
    v_key text;
    v_type public.custom_field_type;
    v_scope public.custom_field_scope;
    v_options jsonb;
begin

    perform private.require_json_object(
        p_definition,
        'Custom field definition'
    );


    -- Reject unsupported or protected properties.

    if exists (
        select 1
        from jsonb_object_keys(p_definition) k(key)
        where k.key not in (
            'field_key',
            'field_label',
            'description',
            'field_type',
            'field_scope',
            'is_required',
            'options'
        )
    ) then

        raise exception
            'Unsupported custom field definition property'
            using errcode = '22023';

    end if;


    -- Validate required string properties.

    if jsonb_typeof(
        p_definition -> 'field_key'
    ) is distinct from 'string'

       or jsonb_typeof(
           p_definition -> 'field_label'
       ) is distinct from 'string'

       or jsonb_typeof(
           p_definition -> 'field_type'
       ) is distinct from 'string'

       or jsonb_typeof(
           p_definition -> 'field_scope'
       ) is distinct from 'string'

    then

        raise exception
            'Field key, label, type and scope are required strings'
            using errcode = '22023';

    end if;


    v_key := p_definition ->> 'field_key';

    if v_key !~ '^[a-z][a-z0-9_]{0,63}$' then

        raise exception
            'Field key must contain 1 to 64 lowercase letters, numbers or underscores and start with a letter'
            using errcode = '22023';

    end if;


    perform private.require_record_name(
        p_definition ->> 'field_label'
    );


    if (p_definition ->> 'field_label')
        !~ '[^[:space:]]' then

        raise exception
            'Field label cannot contain only whitespace'
            using errcode = '22023';

    end if;


    if p_definition ? 'description'

       and jsonb_typeof(
           p_definition -> 'description'
       ) not in ('string', 'null')

    then

        raise exception
            'Field description must be text or null'
            using errcode = '22023';

    end if;


    if length(
        p_definition ->> 'description'
    ) > 10000 then

        raise exception
            'Field description cannot exceed 10000 characters'
            using errcode = '22023';

    end if;


    if p_definition ? 'is_required'

       and jsonb_typeof(
           p_definition -> 'is_required'
       ) is distinct from 'boolean'

    then

        raise exception
            'Required status must be a boolean'
            using errcode = '22023';

    end if;


    begin

        v_type :=
            (p_definition ->> 'field_type')
                ::public.custom_field_type;

        v_scope :=
            (p_definition ->> 'field_scope')
                ::public.custom_field_scope;

    exception
        when invalid_text_representation then

            raise exception
                'Unsupported custom field type or scope'
                using errcode = '22023';

    end;


    v_options := coalesce(
        p_definition -> 'options',
        '[]'::jsonb
    );


    perform private.validate_custom_field_options(
        v_type,
        v_options
    );

end;
$$;


create function private.validate_custom_field_target_value(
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
    v_definition public.custom_field_definitions%rowtype;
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


    perform private.validate_custom_field_input(
        v_definition.field_type,
        p_value,
        v_definition.options
    );


    -- Required values must be populated.

    if v_definition.is_required

       and not private.is_custom_field_value_present(
           p_value
       )

    then

        raise exception
            'Required custom field "%" cannot be empty',
            v_definition.field_label
            using errcode = '22023';

    end if;


    -- Multi-select values cannot contain duplicates.

    if v_definition.field_type = 'multi_select' then

        if exists (
            select 1
            from jsonb_array_elements(p_value) o(value)
            group by o.value
            having count(*) > 1
        ) then

            raise exception
                'Duplicate selected options are not permitted'
                using errcode = '22023';

        end if;

    end if;


    -- File values must reference an existing attachment
    -- belonging to the exact target record.

    if v_definition.field_type = 'file' then

        if not exists (

            select 1
            from public.attachments a

            where a.id =
                (p_value #>> '{}')::uuid

              and a.project_id = p_project_id

              and a.activity_id
                  is not distinct from p_activity_id

              and a.is_deleted = false

        ) then

            raise exception
                'Attachment does not belong to this record or is unavailable'
                using errcode = '22023';

        end if;

    end if;

end;
$$;


create function private.insert_custom_field_initial_values(
    p_project_id uuid,
    p_definition_id uuid,
    p_initial_values jsonb,
    p_user_id uuid
)
returns integer
language plpgsql
set search_path = ''
as $$
declare
    v_entry jsonb;
    v_activity_id uuid;
    v_value jsonb;

    v_seen_targets text[] :=
        array[]::text[];

    v_target_key text;
    v_inserted_count integer := 0;
begin

    perform private.require_custom_field_definition(
        p_project_id,
        p_definition_id,
        true
    );


    perform private.require_json_array(
        p_initial_values,
        'Initial custom field values'
    );


    for v_entry in

        select value
        from jsonb_array_elements(
            p_initial_values
        )

    loop

        perform private.require_json_object(
            v_entry,
            'Initial custom field value'
        );


        if exists (
            select 1
            from jsonb_object_keys(v_entry) k(key)
            where k.key not in (
                'activity_id',
                'value'
            )
        ) then

            raise exception
                'Unsupported initial value property'
                using errcode = '22023';

        end if;


        if not (v_entry ? 'activity_id')

           or not (v_entry ? 'value')

        then

            raise exception
                'Each initial value requires activity_id and value'
                using errcode = '22023';

        end if;


        if jsonb_typeof(
            v_entry -> 'activity_id'
        ) not in ('string', 'null') then

            raise exception
                'Activity identifier must be a UUID or null'
                using errcode = '22023';

        end if;


        begin

            v_activity_id :=
                (v_entry ->> 'activity_id')::uuid;

        exception
            when invalid_text_representation then

                raise exception
                    'Invalid activity identifier'
                    using errcode = '22023';

        end;


        v_value := v_entry -> 'value';


        -- Reject duplicate targets.

        v_target_key := coalesce(
            v_activity_id::text,
            'project'
        );


        if v_target_key = any(v_seen_targets) then

            raise exception
                'Duplicate initial value target'
                using errcode = '22023';

        end if;


        v_seen_targets := array_append(
            v_seen_targets,
            v_target_key
        );


        perform private.validate_custom_field_target_value(
            p_project_id,
            v_activity_id,
            p_definition_id,
            v_value
        );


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
            v_activity_id,
            p_definition_id,
            v_value,
            p_user_id,
            p_user_id
        );


        v_inserted_count :=
            v_inserted_count + 1;

    end loop;


    -- Reject incomplete required field backfill.

    perform private.validate_required_custom_fields(
        p_project_id,
        p_definition_id
    );


    return v_inserted_count;

end;
$$;


create function public.prepare_custom_field_creation(
    p_project_id uuid,
    p_field_scope public.custom_field_scope
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    v_user_id uuid;
    v_targets jsonb;
    v_reserved_keys jsonb;
begin

    v_user_id :=
        private.require_project_manager(
            p_project_id
        );


    perform private.require_active_project(
        p_project_id
    );


    if p_field_scope is null then

        raise exception
            'Custom field scope is required'
            using errcode = '22023';

    end if;


    with targets as (

        select
            null::uuid as activity_id,
            p.name as target_name,
            p.name as hierarchy_path,
            0 as target_order

        from public.projects p

        where p.id = p_project_id
          and p.is_deleted = false
          and p_field_scope in ('project', 'both')


        union all


        select
            a.id,
            a.name,
            private.get_activity_hierarchy_path(a.id),
            1

        from public.activities a

        where a.project_id = p_project_id
          and a.is_deleted = false
          and p_field_scope in ('activity', 'both')

    )

    select coalesce(

        jsonb_agg(

            jsonb_build_object(
                'activity_id', t.activity_id,
                'target_name', t.target_name,
                'hierarchy_path', t.hierarchy_path,
                'target_type',
                    case
                        when t.activity_id is null
                            then 'project'
                        else 'activity'
                    end
            )

            order by
                t.target_order,
                t.hierarchy_path,
                t.activity_id

        ),

        '[]'::jsonb

    )

    into v_targets
    from targets t;


    select coalesce(

        jsonb_agg(
            d.field_key
            order by d.field_key
        ),

        '[]'::jsonb

    )

    into v_reserved_keys

    from public.custom_field_definitions d

    where d.project_id = p_project_id;


    return jsonb_build_object(

        'project_id', p_project_id,

        'field_scope', p_field_scope,

        'targets', v_targets,

        'target_count',
            jsonb_array_length(v_targets),

        'reserved_field_keys',
            v_reserved_keys,

        'can_create_field', true,

        'snapshot_token',

            private.get_custom_field_creation_snapshot(
                p_project_id
            )

    );

end;
$$;


create function public.create_custom_field_definition(
    p_project_id uuid,
    p_definition jsonb,
    p_initial_values jsonb,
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

    v_definition public.custom_field_definitions%rowtype;

    v_current_token text;
    v_sort_order integer;
    v_inserted_count integer;
    v_previous_reason text;
    v_reason text;
begin

    -- Authorization and project-level serialization.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );


    -- Optimistic concurrency.

    v_current_token :=
        private.get_custom_field_creation_snapshot(
            p_project_id
        );


    perform private.validate_custom_field_snapshot(
        v_current_token,
        p_expected_snapshot_token
    );


    -- Validate input before creating records.

    perform private.validate_custom_field_creation_payload(
        p_definition
    );


    perform private.require_json_array(
        p_initial_values,
        'Initial custom field values'
    );


    -- Field keys remain reserved even after deactivation.

    if exists (

        select 1
        from public.custom_field_definitions d

        where d.project_id = p_project_id

          and d.field_key =
              p_definition ->> 'field_key'

    ) then

        raise exception
            'Custom field key already exists in this project'
            using errcode = '23505';

    end if;


    -- Append the new definition to the display order.

    select coalesce(
        max(d.sort_order),
        -1
    ) + 1

    into v_sort_order

    from public.custom_field_definitions d

    where d.project_id = p_project_id;


    -- Preserve the existing audit context.

    v_previous_reason :=
        private.get_audit_reason();


    v_reason := coalesce(

        nullif(
            btrim(p_reason),
            ''
        ),

        'Custom field definition created'

    );


    perform private.set_audit_reason(
        v_reason
    );


    -- Create the field definition.

    insert into public.custom_field_definitions (
        project_id,
        field_key,
        field_label,
        description,
        field_type,
        field_scope,
        is_required,
        options,
        sort_order,
        is_active,
        created_by,
        updated_by
    )
    values (
        p_project_id,

        p_definition ->> 'field_key',

        private.require_record_name(
            p_definition ->> 'field_label'
        ),

        p_definition ->> 'description',

        (p_definition ->> 'field_type')
            ::public.custom_field_type,

        (p_definition ->> 'field_scope')
            ::public.custom_field_scope,

        coalesce(
            (p_definition ->> 'is_required')::boolean,
            false
        ),

        coalesce(
            p_definition -> 'options',
            '[]'::jsonb
        ),

        v_sort_order,

        true,

        v_user_id,

        v_user_id
    )

    returning *
    into v_definition;


    -- Insert and validate all supplied initial values.

    v_inserted_count :=
        private.insert_custom_field_initial_values(
            p_project_id,
            v_definition.id,
            p_initial_values,
            v_user_id
        );


    -- Restore the previous audit context.

    perform private.set_audit_reason(
        v_previous_reason
    );


    return jsonb_build_object(

        'project_id', p_project_id,

        'definition_id', v_definition.id,

        'definition', to_jsonb(v_definition),

        'initial_values_created',
            v_inserted_count,

        'definition_snapshot_token',

            private.get_custom_field_definition_snapshot(
                p_project_id,
                v_definition.id
            ),

        'creation_snapshot_token',

            private.get_custom_field_creation_snapshot(
                p_project_id
            )

    );

end;
$$;

revoke all on function
    private.get_custom_field_creation_snapshot(uuid)
from public, anon, authenticated;

revoke all on function
    private.validate_custom_field_creation_payload(jsonb)
from public, anon, authenticated;

revoke all on function
    private.validate_custom_field_target_value(
        uuid, uuid, uuid, jsonb
    )
from public, anon, authenticated;

revoke all on function
    private.insert_custom_field_initial_values(
        uuid, uuid, jsonb, uuid
    )
from public, anon, authenticated;

revoke all on function
    public.prepare_custom_field_creation(
        uuid, public.custom_field_scope
    )
from public, anon, authenticated;

revoke all on function
    public.create_custom_field_definition(
        uuid, jsonb, jsonb, text, text
    )
from public, anon, authenticated;


comment on function
    private.get_custom_field_creation_snapshot(uuid)
is 'Generates a creation concurrency token from existing definitions and applicable activity identifiers.';

comment on function
    private.insert_custom_field_initial_values(
        uuid, uuid, jsonb, uuid
    )
is 'Inserts manually supplied initial custom field values and validates required field completeness.';

comment on function
    public.prepare_custom_field_creation(
        uuid, public.custom_field_scope
    )
is 'Returns PM-authorized field creation targets, reserved keys and a concurrency token.';

comment on function
    public.create_custom_field_definition(
        uuid, jsonb, jsonb, text, text
    )
is 'Atomically creates a custom field definition and initial values with authorization, concurrency protection and Audit History.';
