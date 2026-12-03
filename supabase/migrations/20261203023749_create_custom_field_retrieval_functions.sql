
create function private.build_custom_field_value_response(
    p_project_id uuid,
    p_activity_id uuid,
    p_definition_id uuid,
    p_can_manage boolean
)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare

    v_definition public.custom_field_definitions%rowtype;

    v_value public.custom_field_values%rowtype;

    v_has_value boolean;
    v_is_locked boolean;
    v_is_populated boolean;

    v_attachment jsonb;
    v_snapshot_token text;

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

      and v.field_definition_id =
          p_definition_id

      and v.activity_id
          is not distinct from p_activity_id;


    v_has_value := found;

    v_is_locked := coalesce(
        v_value.is_locked,
        false
    );

    v_is_populated :=
        private.is_custom_field_value_present(
            v_value.field_value
        );


    -- Resolve file attachment information.

    if v_definition.field_type = 'file'
       and v_has_value then

        select jsonb_build_object(

            'id', a.id,

            'original_file_name',
                a.original_file_name,

            'mime_type', a.mime_type,

            'file_size_bytes',
                a.file_size_bytes,

            'uploaded_at', a.uploaded_at,

            'is_available',
                not a.is_deleted

        )

        into v_attachment

        from public.attachments a

        where a.project_id = p_project_id

          and a.activity_id
              is not distinct from p_activity_id

          and a.id =
              (v_value.field_value #>> '{}')::uuid;


        v_is_populated :=
            v_is_populated

            and coalesce(

                (v_attachment ->> 'is_available')
                    ::boolean,

                false

            );

    end if;


    -- Editing tokens are returned only to PMs.

    if p_can_manage then

        v_snapshot_token :=
            private.get_custom_field_value_snapshot(
                p_project_id,
                p_activity_id,
                p_definition_id
            );

    end if;


    return jsonb_build_object(

        'definition_id', v_definition.id,

        'project_id', p_project_id,

        'activity_id', p_activity_id,

        'field_key', v_definition.field_key,

        'field_label', v_definition.field_label,

        'description', v_definition.description,

        'field_type', v_definition.field_type,

        'field_scope', v_definition.field_scope,

        'is_required', v_definition.is_required,

        'options', v_definition.options,

        'sort_order', v_definition.sort_order,

        'is_active', v_definition.is_active,

        'value_id', v_value.id,

        'field_value', v_value.field_value,

        'has_value', v_has_value,

        'is_populated', v_is_populated,

        'is_missing_required',

            v_definition.is_required
            and not v_is_populated,

        'is_locked', v_is_locked,

        'locked_at', v_value.locked_at,

        'locked_by', v_value.locked_by,

        'value_created_at', v_value.created_at,

        'value_updated_at', v_value.updated_at,

        'attachment', v_attachment,

        'can_edit',

            coalesce(p_can_manage, false)
            and not v_is_locked,

        'can_clear',

            coalesce(p_can_manage, false)
            and v_has_value
            and not v_is_locked
            and not v_definition.is_required,

        'snapshot_token', v_snapshot_token

    );

end;
$$;


create function public.get_custom_field_definitions(
    p_project_id uuid,
    p_include_inactive boolean default false
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare

    v_user_id uuid;

    v_can_manage boolean;

    v_definitions jsonb;

begin

    v_user_id :=
        private.require_active_user();


    if not private.can_access_project(
        p_project_id
    ) then

        raise exception
            'Project access denied'
            using errcode = '42501';

    end if;


    perform private.require_active_project(
        p_project_id
    );


    v_can_manage :=
        private.can_manage_project(
            p_project_id
        );


    if coalesce(p_include_inactive, false)
       and not v_can_manage then

        raise exception
            'Only Project Managers can view inactive custom field definitions'
            using errcode = '42501';

    end if;


    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'id', d.id,

                'project_id', d.project_id,

                'field_key', d.field_key,

                'field_label', d.field_label,

                'description', d.description,

                'field_type', d.field_type,

                'field_scope', d.field_scope,

                'is_required', d.is_required,

                'options', d.options,

                'sort_order', d.sort_order,

                'is_active', d.is_active,

                'created_at', d.created_at,

                'updated_at', d.updated_at,

                'value_count',
                    stats.value_count,

                'locked_value_count',
                    stats.locked_value_count,

                'has_values',
                    stats.value_count > 0,

                'has_locked_values',
                    stats.locked_value_count > 0,

                'can_edit_definition',
                    v_can_manage and d.is_active,

                'can_change_type',

                    v_can_manage
                    and d.is_active
                    and stats.value_count = 0,

                'can_change_scope',

                    v_can_manage
                    and d.is_active
                    and stats.value_count = 0,

                'can_deactivate',

                    v_can_manage
                    and d.is_active
                    and stats.locked_value_count = 0,

                'snapshot_token',

                    case

                        when v_can_manage then

                            private.get_custom_field_definition_snapshot(
                                p_project_id,
                                d.id
                            )

                        else null

                    end

            )

            order by
                d.sort_order,
                d.field_label,
                d.id

        ),

        '[]'::jsonb

    )

    into v_definitions

    from public.custom_field_definitions d

    cross join lateral (

        select

            count(*) as value_count,

            count(*) filter (
                where v.is_locked
            ) as locked_value_count

        from public.custom_field_values v

        where v.project_id = p_project_id

          and v.field_definition_id = d.id

    ) stats

    where d.project_id = p_project_id

      and (

          d.is_active = true

          or (

              v_can_manage

              and coalesce(
                  p_include_inactive,
                  false
              )

          )

      );


    return jsonb_build_object(

        'project_id', p_project_id,

        'can_manage_fields', v_can_manage,

        'definitions', v_definitions,

        'definition_count',

            jsonb_array_length(
                v_definitions
            )

    );

end;
$$;


create function public.get_custom_field_values(
    p_project_id uuid,
    p_activity_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare

    v_user_id uuid;

    v_can_manage boolean;

    v_fields jsonb;

    v_missing_required_count integer;

begin

    v_user_id :=
        private.require_active_user();


    if not private.can_access_project(
        p_project_id
    ) then

        raise exception
            'Project access denied'
            using errcode = '42501';

    end if;


    perform private.require_active_project(
        p_project_id
    );


    if p_activity_id is not null then

        perform private.require_active_activity(
            p_project_id,
            p_activity_id
        );

    end if;


    v_can_manage :=
        private.can_manage_project(
            p_project_id
        );


    select coalesce(

        jsonb_agg(

            private.build_custom_field_value_response(

                p_project_id,

                p_activity_id,

                d.id,

                v_can_manage

            )

            order by
                d.sort_order,
                d.field_label,
                d.id

        ),

        '[]'::jsonb

    )

    into v_fields

    from public.custom_field_definitions d

    where d.project_id = p_project_id

      and d.is_active = true

      and (

          d.field_scope = 'both'

          or (

              p_activity_id is null

              and d.field_scope = 'project'

          )

          or (

              p_activity_id is not null

              and d.field_scope = 'activity'

          )

      );


    select count(*)::integer

    into v_missing_required_count

    from jsonb_array_elements(v_fields) f(value)

    where (

        f.value ->> 'is_missing_required'

    )::boolean = true;


    return jsonb_build_object(

        'project_id', p_project_id,

        'activity_id', p_activity_id,

        'target_type',

            case

                when p_activity_id is null
                    then 'project'

                else 'activity'

            end,

        'can_manage_fields', v_can_manage,

        'fields', v_fields,

        'field_count',

            jsonb_array_length(v_fields),

        'missing_required_count',

            v_missing_required_count,

        'required_fields_complete',

            v_missing_required_count = 0

    );

end;
$$;


create function public.get_custom_field_definition_details(
    p_project_id uuid,
    p_definition_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare

    v_user_id uuid;

    v_definition public.custom_field_definitions%rowtype;

    v_targets jsonb;

    v_value_count integer;

    v_locked_value_count integer;

    v_missing_required_count integer;

begin

    v_user_id :=
        private.require_project_manager(
            p_project_id
        );


    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            false
        );


    select

        count(*)::integer,

        count(*) filter (
            where v.is_locked
        )::integer

    into

        v_value_count,

        v_locked_value_count

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id;


    -- Inactive definitions are retained for history.
    -- Active value-entry targets are not returned.

    if not v_definition.is_active then

        return jsonb_build_object(

            'definition', to_jsonb(v_definition),

            'targets', '[]'::jsonb,

            'target_count', 0,

            'value_count', v_value_count,

            'locked_value_count',
                v_locked_value_count,

            'missing_required_count', 0,

            'can_manage_fields', false,

            'snapshot_token',

                private.get_custom_field_definition_snapshot(
                    p_project_id,
                    p_definition_id
                )

        );

    end if;


    with targets as (

        -- Main project target.

        select

            null::uuid as activity_id,

            p.name as target_name,

            p.name as hierarchy_path,

            0 as target_order

        from public.projects p

        where p.id = p_project_id

          and p.is_deleted = false

          and v_definition.field_scope
              in ('project', 'both')


        union all


        -- All applicable non-deleted activities.

        select

            a.id,

            a.name,

            private.get_activity_hierarchy_path(
                a.id
            ),

            1

        from public.activities a

        where a.project_id = p_project_id

          and a.is_deleted = false

          and v_definition.field_scope
              in ('activity', 'both')

    )

    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'activity_id', t.activity_id,

                'target_name', t.target_name,

                'hierarchy_path',
                    t.hierarchy_path,

                'target_type',

                    case

                        when t.activity_id is null
                            then 'project'

                        else 'activity'

                    end,

                'field',

                    private.build_custom_field_value_response(

                        p_project_id,

                        t.activity_id,

                        p_definition_id,

                        true

                    )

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


    select count(*)::integer

    into v_missing_required_count

    from jsonb_array_elements(v_targets) t(value)

    where (

        t.value -> 'field'
                ->> 'is_missing_required'

    )::boolean = true;


    return jsonb_build_object(

        'definition', to_jsonb(v_definition),

        'targets', v_targets,

        'target_count',

            jsonb_array_length(v_targets),

        'value_count', v_value_count,

        'locked_value_count',
            v_locked_value_count,

        'missing_required_count',
            v_missing_required_count,

        'can_manage_fields', true,

        'snapshot_token',

            private.get_custom_field_definition_snapshot(

                p_project_id,

                p_definition_id

            )

    );

end;
$$;

revoke all on function
    private.build_custom_field_value_response(
        uuid, uuid, uuid, boolean
    )
from public, anon, authenticated;


revoke all on function
    public.get_custom_field_definitions(
        uuid, boolean
    )
from public, anon, authenticated;


revoke all on function
    public.get_custom_field_values(
        uuid, uuid
    )
from public, anon, authenticated;


revoke all on function
    public.get_custom_field_definition_details(
        uuid, uuid
    )
from public, anon, authenticated;


comment on function
    private.build_custom_field_value_response(
        uuid, uuid, uuid, boolean
    )
is 'Builds typed custom field responses with lock metadata, attachment availability and authorized concurrency tokens.';


comment on function
    public.get_custom_field_definitions(
        uuid, boolean
    )
is 'Returns authorized project custom field definitions and configuration permissions.';


comment on function
    public.get_custom_field_values(
        uuid, uuid
    )
is 'Returns applicable project or activity custom fields, including unsaved fields and immutable planned date metadata.';


comment on function
    public.get_custom_field_definition_details(
        uuid, uuid
    )
is 'Returns PM-authorized definition details and applicable project and activity targets for field management.';