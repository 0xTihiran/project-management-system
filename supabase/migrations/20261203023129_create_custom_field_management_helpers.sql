create function private.require_custom_field_definition(
    p_project_id uuid,
    p_definition_id uuid,
    p_require_active boolean default true
)
returns public.custom_field_definitions
language plpgsql
stable
set search_path = ''
as $$
declare
    v_definition public.custom_field_definitions%rowtype;
begin

    perform private.require_active_project(
        p_project_id
    );

    select d.*
    into v_definition
    from public.custom_field_definitions d
    where d.id = p_definition_id
      and d.project_id = p_project_id;

    if not found then
        raise exception
            'Custom field definition not found in this project'
            using errcode = '22023';
    end if;

    if p_require_active
       and not v_definition.is_active then

        raise exception
            'Custom field definition is inactive'
            using errcode = '22023';

    end if;

    return v_definition;

end;
$$;

create function private.validate_custom_field_target(
    p_project_id uuid,
    p_activity_id uuid,
    p_definition_id uuid
)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
    v_definition public.custom_field_definitions%rowtype;
begin

    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            true
        );

    if p_activity_id is null then

        if v_definition.field_scope = 'activity' then

            raise exception
                'Custom field is restricted to activities'
                using errcode = '22023';

        end if;

    else

        perform private.require_active_activity(
            p_project_id,
            p_activity_id
        );

        if v_definition.field_scope = 'project' then

            raise exception
                'Custom field is restricted to projects'
                using errcode = '22023';

        end if;

    end if;

end;
$$;


create function private.validate_custom_field_options(
    p_type public.custom_field_type,
    p_options jsonb
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin

    if p_type is null then

        raise exception
            'Custom field type is required'
            using errcode = '22023';

    end if;

    perform private.require_json_array(
        p_options,
        'Custom field options'
    );

    if p_type in ('select', 'multi_select') then

        if jsonb_array_length(p_options) = 0 then

            raise exception
                'Selectable fields require at least one option'
                using errcode = '22023';

        end if;

        if jsonb_array_length(p_options) > 200 then

            raise exception
                'A custom field cannot exceed 200 options'
                using errcode = '22023';

        end if;

        if exists (

            select 1
            from jsonb_array_elements(p_options) o(value)

            where jsonb_typeof(o.value) <> 'string'

               or (o.value #>> '{}') !~ '[^[:space:]]'

               or length(o.value #>> '{}') > 250

        ) then

            raise exception
                'Options must be non-empty strings of at most 250 characters'
                using errcode = '22023';

        end if;

        if exists (

            select lower(btrim(o.value #>> '{}'))

            from jsonb_array_elements(p_options) o(value)

            group by lower(btrim(o.value #>> '{}'))

            having count(*) > 1

        ) then

            raise exception
                'Duplicate custom field options are not permitted'
                using errcode = '22023';

        end if;

    else

        if jsonb_array_length(p_options) <> 0 then

            raise exception
                'Only select and multi-select fields support options'
                using errcode = '22023';

        end if;

    end if;

end;
$$;


create function private.is_custom_field_value_present(
    p_value jsonb
)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
begin

    if p_value is null
       or p_value = 'null'::jsonb then

        return false;

    end if;

    case jsonb_typeof(p_value)

        when 'string' then

            return (p_value #>> '{}')
                ~ '[^[:space:]]';

        when 'array' then

            return jsonb_array_length(p_value) > 0;

        when 'object' then

            return false;

        when 'boolean' then

            return true;

        when 'number' then

            return true;

        else

            return false;

    end case;

end;
$$;


create function private.validate_required_custom_fields(
    p_project_id uuid,
    p_definition_id uuid default null
)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare

    v_missing record;
    v_value record;

begin

    perform private.require_active_project(
        p_project_id
    );

    if p_definition_id is not null then

        perform private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            false
        );

    end if;


    -- Identify missing required values.

    with required_definitions as (

        select d.*

        from public.custom_field_definitions d

        where d.project_id = p_project_id
          and d.is_active = true
          and d.is_required = true

          and (
              p_definition_id is null
              or d.id = p_definition_id
          )

    ),

    required_targets as (

        -- Main project.

        select

            d.id as definition_id,
            d.field_label,
            null::uuid as activity_id,
            'Project'::text as target_name

        from required_definitions d

        where d.field_scope in ('project', 'both')


        union all


        -- All non-deleted activities.

        select

            d.id,
            d.field_label,
            a.id,
            a.name

        from required_definitions d

        join public.activities a
          on a.project_id = d.project_id

        where a.is_deleted = false

          and d.field_scope in (
              'activity',
              'both'
          )

    )

    select

        t.definition_id,
        t.field_label,
        t.activity_id,
        t.target_name

    into v_missing

    from required_targets t

    left join public.custom_field_values v

      on v.project_id = p_project_id

     and v.field_definition_id =
         t.definition_id

     and v.activity_id
         is not distinct from t.activity_id

    where not private.is_custom_field_value_present(
        v.field_value
    )

    order by
        t.definition_id,
        t.activity_id nulls first

    limit 1;


    if found then

        raise exception
            'Required custom field "%" is missing for "%"',
            v_missing.field_label,
            v_missing.target_name

            using errcode = '22023';

    end if;


    -- Validate populated required values.

    for v_value in

        select

            d.field_type,
            d.field_label,
            d.options,
            v.activity_id,
            v.field_value

        from public.custom_field_definitions d

        join public.custom_field_values v

          on v.field_definition_id = d.id
         and v.project_id = d.project_id

        where d.project_id = p_project_id

          and d.is_active = true
          and d.is_required = true

          and (
              p_definition_id is null
              or d.id = p_definition_id
          )

          and (

              (
                  v.activity_id is null
                  and d.field_scope in ('project', 'both')
              )

              or

              (
                  v.activity_id is not null
                  and d.field_scope in ('activity', 'both')

                  and exists (

                      select 1
                      from public.activities a

                      where a.id = v.activity_id
                        and a.project_id = p_project_id
                        and a.is_deleted = false

                  )
              )

          )

    loop

        perform private.validate_custom_field_input(
            v_value.field_type,
            v_value.field_value,
            v_value.options
        );


        -- Required file references must remain valid.

        if v_value.field_type = 'file' then

            if not exists (

                select 1
                from public.attachments a

                where a.id =
                    (v_value.field_value #>> '{}')::uuid

                  and a.project_id = p_project_id

                  and a.activity_id
                      is not distinct from v_value.activity_id

                  and a.is_deleted = false

            ) then

                raise exception
                    'Required file field "%" references an unavailable attachment',
                    v_value.field_label

                    using errcode = '22023';

            end if;

        end if;

    end loop;

end;
$$;


create function private.get_custom_field_definition_snapshot(
    p_project_id uuid,
    p_definition_id uuid
)
returns text
language plpgsql
stable
set search_path = ''
as $$
declare

    v_definition public.custom_field_definitions%rowtype;

    v_values jsonb;
    v_activities jsonb;
    v_attachments jsonb;

    v_snapshot jsonb;

begin

    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            false
        );


    select coalesce(

        jsonb_agg(
            to_jsonb(v)
            order by v.id
        ),

        '[]'::jsonb

    )
    into v_values

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id;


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


    select coalesce(

        jsonb_agg(
            to_jsonb(a)
            order by a.id
        ),

        '[]'::jsonb

    )
    into v_attachments

    from public.attachments a

    where a.project_id = p_project_id

      and v_definition.field_type = 'file'

      and exists (

          select 1
          from public.custom_field_values v

          where v.project_id = p_project_id

            and v.field_definition_id =
                p_definition_id

            and v.field_value #>> '{}' =
                a.id::text

      );


    v_snapshot := jsonb_build_object(

        'project_id', p_project_id,

        'definition',
            to_jsonb(v_definition),

        'values', v_values,

        'activities', v_activities,

        'attachments', v_attachments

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


create function private.get_custom_field_value_snapshot(
    p_project_id uuid,
    p_activity_id uuid,
    p_definition_id uuid
)
returns text
language plpgsql
stable
set search_path = ''
as $$
declare

    v_definition public.custom_field_definitions%rowtype;

    v_value jsonb;
    v_attachment jsonb;
    v_snapshot jsonb;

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


    select to_jsonb(v)

    into v_value

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id

      and v.activity_id
          is not distinct from p_activity_id;


    if v_definition.field_type = 'file'
       and v_value is not null then

        select to_jsonb(a)

        into v_attachment

        from public.attachments a

        where a.project_id = p_project_id

          and a.activity_id
              is not distinct from p_activity_id

          and a.id::text =
              v_value ->> 'field_value';

    end if;


    v_snapshot := jsonb_build_object(

        'project_id', p_project_id,

        'activity_id', p_activity_id,

        'definition',
            to_jsonb(v_definition),

        'value', v_value,

        'attachment', v_attachment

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

create function private.validate_custom_field_snapshot(
    p_current_snapshot_token text,
    p_expected_snapshot_token text
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin

    if p_expected_snapshot_token is null

       or p_expected_snapshot_token
          !~ '^[0-9a-f]{64}$' then

        raise exception
            'A valid custom field snapshot token is required'

            using errcode = '22023';

    end if;


    if p_current_snapshot_token
       is distinct from p_expected_snapshot_token then

        raise exception
            'Custom field information has changed. Reload the latest information before saving'

            using errcode = '40001';

    end if;

end;
$$;

revoke all on function
    private.require_custom_field_definition(
        uuid, uuid, boolean
    )
from public, anon, authenticated;

revoke all on function
    private.validate_custom_field_target(
        uuid, uuid, uuid
    )
from public, anon, authenticated;

revoke all on function
    private.validate_custom_field_options(
        public.custom_field_type, jsonb
    )
from public, anon, authenticated;

revoke all on function
    private.is_custom_field_value_present(jsonb)
from public, anon, authenticated;

revoke all on function
    private.validate_required_custom_fields(
        uuid, uuid
    )
from public, anon, authenticated;

revoke all on function
    private.get_custom_field_definition_snapshot(
        uuid, uuid
    )
from public, anon, authenticated;

revoke all on function
    private.get_custom_field_value_snapshot(
        uuid, uuid, uuid
    )
from public, anon, authenticated;

revoke all on function
    private.validate_custom_field_snapshot(
        text, text
    )
from public, anon, authenticated;


comment on function
    private.validate_required_custom_fields(uuid, uuid)
is 'Validates required custom fields across applicable non-deleted project and activity records.';

comment on function
    private.get_custom_field_definition_snapshot(uuid, uuid)
is 'Generates a deterministic definition-level concurrency token including stored values and applicable records.';

comment on function
    private.get_custom_field_value_snapshot(uuid, uuid, uuid)
is 'Generates a deterministic concurrency token for one custom field and target record.';

comment on function
    private.validate_custom_field_snapshot(text, text)
is 'Rejects missing, malformed or stale custom field concurrency tokens.';