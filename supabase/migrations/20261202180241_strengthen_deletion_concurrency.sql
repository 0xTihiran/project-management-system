
-- =====================================================
-- Verify existing deletion functions
-- =====================================================

do $$
begin

    if to_regprocedure(
        'public.delete_activity(uuid,uuid,timestamptz,text)'
    ) is null then
        raise exception 'Existing delete_activity function is missing';
    end if;

    if to_regprocedure(
        'public.delete_project(uuid,timestamptz,text)'
    ) is null then
        raise exception 'Existing delete_project function is missing';
    end if;

end;
$$;


-- =====================================================
-- Generate a deletion snapshot
-- =====================================================

create function private.get_deletion_snapshot(
    p_project_id uuid,
    p_activity_id uuid
)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare

    v_activity_ids uuid[];

    v_project jsonb;
    v_activities jsonb;
    v_attachments jsonb;
    v_dependencies jsonb;
    v_members jsonb;
    v_reminders jsonb;
    v_custom_fields jsonb;

    v_snapshot jsonb;

begin

    perform private.require_active_project(
        p_project_id
    );

    if p_activity_id is null then

        select coalesce(
            array_agg(a.id order by a.id),
            array[]::uuid[]
        )
        into v_activity_ids
        from public.activities a
        where a.project_id = p_project_id;

    else

        perform private.require_active_activity(
            p_project_id,
            p_activity_id
        );

        v_activity_ids :=
            private.get_activity_subtree_ids(
                p_project_id,
                p_activity_id
            );

    end if;


    -- Project information

    select to_jsonb(p)
    into v_project
    from public.projects p
    where p.id = p_project_id;


    -- Affected activities

    select coalesce(
        jsonb_agg(to_jsonb(a) order by a.id),
        '[]'::jsonb
    )
    into v_activities
    from public.activities a
    where a.project_id = p_project_id
      and a.id = any(v_activity_ids)
      and a.is_deleted = false;


    -- Affected attachments

    select coalesce(
        jsonb_agg(to_jsonb(a) order by a.id),
        '[]'::jsonb
    )
    into v_attachments
    from public.attachments a
    where a.project_id = p_project_id
      and a.is_deleted = false
      and (
          p_activity_id is null
          or a.activity_id = any(v_activity_ids)
      );


    -- Affected dependencies

    select coalesce(
        jsonb_agg(to_jsonb(d) order by d.id),
        '[]'::jsonb
    )
    into v_dependencies
    from public.activity_dependencies d
    where d.project_id = p_project_id
      and d.is_active = true
      and (
          p_activity_id is null
          or d.predecessor_id = any(v_activity_ids)
          or d.successor_id = any(v_activity_ids)
      );


    -- Affected custom field values

    select coalesce(
        jsonb_agg(to_jsonb(c) order by c.id),
        '[]'::jsonb
    )
    into v_custom_fields
    from public.custom_field_values c
    where c.project_id = p_project_id
      and (
          p_activity_id is null
          or c.activity_id = any(v_activity_ids)
      );


    -- Project-level deletion records

    if p_activity_id is null then

        select coalesce(
            jsonb_agg(to_jsonb(m) order by m.id),
            '[]'::jsonb
        )
        into v_members
        from public.project_members m
        where m.project_id = p_project_id
          and m.is_active = true;

        select to_jsonb(r)
        into v_reminders
        from public.project_reminder_settings r
        where r.project_id = p_project_id;

    else

        v_members := '[]'::jsonb;
        v_reminders := null;

    end if;


    -- Deterministic snapshot content

    v_snapshot := jsonb_build_object(

        'project_id', p_project_id,
        'activity_id', p_activity_id,
        'project', v_project,
        'activities', v_activities,
        'attachments', v_attachments,
        'dependencies', v_dependencies,
        'custom_fields', v_custom_fields,
        'members', v_members,
        'reminders', v_reminders

    );


    -- Return token and affected record counts

    return jsonb_build_object(

        'snapshot_token',
            encode(
                sha256(
                    convert_to(
                        v_snapshot::text,
                        'UTF8'
                    )
                ),
                'hex'
            ),

        'project_id',
            p_project_id,

        'activity_id',
            p_activity_id,

        'activities_affected',
            jsonb_array_length(v_activities),

        'attachments_affected',
            jsonb_array_length(v_attachments),

        'dependencies_affected',
            jsonb_array_length(v_dependencies),

        'custom_field_values_retained',
            jsonb_array_length(v_custom_fields),

        'team_members_affected',
            jsonb_array_length(v_members),

        'project_deletion',
            p_activity_id is null

    );

end;
$$;


-- =====================================================
-- Authorized deletion preview
-- =====================================================

create function public.preview_deletion(
    p_project_id uuid,
    p_activity_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin

    perform private.begin_project_mutation(
        p_project_id
    );

    if p_activity_id is not null then

        perform private.require_editable_activity_structure(
            p_project_id
        );

        perform private.validate_activity_structure_branch(
            p_project_id,
            (
                private.require_active_activity(
                    p_project_id,
                    p_activity_id
                )
            ).parent_id
        );

    end if;

    return private.get_deletion_snapshot(
        p_project_id,
        p_activity_id
    );

end;
$$;


-- =====================================================
-- Validate deletion snapshot
-- =====================================================

create function private.validate_deletion_snapshot(
    p_project_id uuid,
    p_activity_id uuid,
    p_expected_snapshot_token text
)
returns void
language plpgsql
set search_path = ''
as $$
declare

    v_current_snapshot jsonb;

begin

    if p_expected_snapshot_token is null
       or p_expected_snapshot_token
          !~ '^[0-9a-f]{64}$' then

        raise exception
            'A valid deletion snapshot token is required'
            using errcode = '22023';

    end if;

    v_current_snapshot :=
        private.get_deletion_snapshot(
            p_project_id,
            p_activity_id
        );

    if (
        v_current_snapshot ->> 'snapshot_token'
    ) is distinct from p_expected_snapshot_token then

        raise exception
            'Deletion scope has changed. Review the latest deletion preview before continuing'
            using errcode = '40001';

    end if;

end;
$$;


-- =====================================================
-- Snapshot-protected activity deletion
-- =====================================================

create function public.delete_activity(
    p_project_id uuid,
    p_activity_id uuid,
    p_expected_updated_at timestamptz,
    p_reason text,
    p_expected_snapshot_token text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin

    perform private.begin_project_mutation(
        p_project_id
    );

    perform private.validate_deletion_snapshot(
        p_project_id,
        p_activity_id,
        p_expected_snapshot_token
    );

    return public.delete_activity(
        p_project_id,
        p_activity_id,
        p_expected_updated_at,
        p_reason
    );

end;
$$;


-- =====================================================
-- Snapshot-protected project deletion
-- =====================================================

create function public.delete_project(
    p_project_id uuid,
    p_expected_updated_at timestamptz,
    p_reason text,
    p_expected_snapshot_token text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin

    perform private.begin_project_mutation(
        p_project_id
    );

    perform private.validate_deletion_snapshot(
        p_project_id,
        null::uuid,
        p_expected_snapshot_token
    );

    return public.delete_project(
        p_project_id,
        p_expected_updated_at,
        p_reason
    );

end;
$$;


-- =====================================================
-- Execution permission restrictions
-- =====================================================

revoke all on function
    private.get_deletion_snapshot(uuid, uuid)
from public, anon, authenticated;

revoke all on function
    private.validate_deletion_snapshot(uuid, uuid, text)
from public, anon, authenticated;

revoke all on function
    public.preview_deletion(uuid, uuid)
from public, anon, authenticated;

revoke all on function
    public.delete_activity(
        uuid, uuid, timestamptz, text
    )
from public, anon, authenticated;

revoke all on function
    public.delete_activity(
        uuid, uuid, timestamptz, text, text
    )
from public, anon, authenticated;

revoke all on function
    public.delete_project(
        uuid, timestamptz, text
    )
from public, anon, authenticated;

revoke all on function
    public.delete_project(
        uuid, timestamptz, text, text
    )
from public, anon, authenticated;


-- =====================================================
-- Function documentation
-- =====================================================

comment on function public.preview_deletion(uuid, uuid)
is 'Authorized deletion preview with affected record counts and deterministic snapshot token.';

comment on function public.delete_activity(
    uuid, uuid, timestamptz, text, text
)
is 'Snapshot-protected cascading activity deletion.';

comment on function public.delete_project(
    uuid, timestamptz, text, text
)
is 'Snapshot-protected cascading project deletion.';

comment on function public.delete_activity(
    uuid, uuid, timestamptz, text
)
is 'Internal deletion implementation. Never grant direct application execution.';

comment on function public.delete_project(
    uuid, timestamptz, text
)
is 'Internal project deletion implementation. Never grant direct application execution.';


