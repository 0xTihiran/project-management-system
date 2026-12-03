create function private.get_project_team_snapshot(
    p_project_id uuid
)
returns text
language plpgsql
stable
set search_path = ''
as $$
declare
    v_project public.projects%rowtype;
    v_members jsonb;
    v_snapshot jsonb;
begin

    v_project :=
        private.require_active_project(
            p_project_id
        );

    select coalesce(
        jsonb_agg(
            to_jsonb(m)
            order by m.id
        ),
        '[]'::jsonb
    )
    into v_members
    from public.project_members m
    where m.project_id = p_project_id;

    v_snapshot := jsonb_build_object(
        'project_id', p_project_id,
        'project_manager_id',
            v_project.project_manager_id,
        'members', v_members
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

create function private.validate_project_team_snapshot(
    p_project_id uuid,
    p_expected_snapshot_token text
)
returns void
language plpgsql
set search_path = ''
as $$
begin

    if p_expected_snapshot_token is null

       or p_expected_snapshot_token
          !~ '^[0-9a-f]{64}$' then

        raise exception
            'A valid project team snapshot token is required'
            using errcode = '22023';

    end if;

    if private.get_project_team_snapshot(
        p_project_id
    ) is distinct from p_expected_snapshot_token then

        raise exception
            'Project team has changed. Reload the latest team information'
            using errcode = '40001';

    end if;

end;
$$;


create function public.get_project_team(
    p_project_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare

    v_project public.projects%rowtype;

    v_owner jsonb;
    v_members jsonb;

    v_can_manage boolean;
    v_snapshot_token text;

begin

    perform private.require_active_user();

    if not private.can_access_project(
        p_project_id
    ) then

        raise exception
            'Project access denied'
            using errcode = '42501';

    end if;

    v_project :=
        private.require_active_project(
            p_project_id
        );

    v_can_manage :=
        private.can_manage_project(
            p_project_id
        );

    select jsonb_build_object(

        'user_id', p.id,
        'full_name', p.full_name,
        'role', p.role,
        'department', p.department,
        'designation', p.designation,
        'avatar_path', p.avatar_path,
        'is_active', p.is_active,
        'is_project_owner', true

    )
    into v_owner

    from public.profiles p

    where p.id =
        v_project.project_manager_id;


    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'membership_id', m.id,
                'user_id', p.id,
                'full_name', p.full_name,
                'role', p.role,
                'department', p.department,
                'designation', p.designation,
                'avatar_path', p.avatar_path,
                'is_active', p.is_active,
                'assigned_at', m.assigned_at,
                'assigned_by', m.assigned_by,
                'is_project_owner', false

            )

            order by p.full_name, p.id

        ),

        '[]'::jsonb

    )
    into v_members

    from public.project_members m

    join public.profiles p
        on p.id = m.user_id

    where m.project_id = p_project_id
      and m.is_active = true;


    if v_can_manage then

        v_snapshot_token :=
            private.get_project_team_snapshot(
                p_project_id
            );

    end if;


    return jsonb_build_object(

        'project_id', p_project_id,
        'project_owner', v_owner,
        'members', v_members,
        'member_count',
            jsonb_array_length(v_members),
        'can_manage_team', v_can_manage,
        'snapshot_token', v_snapshot_token

    );

end;
$$;



create function public.get_assignable_project_users(
    p_project_id uuid,
    p_search text default null,
    p_limit integer default 50,
    p_offset integer default 0
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare

    v_project public.projects%rowtype;
    v_search text;
    v_users jsonb;
    v_total bigint;

begin

    perform private.require_project_manager(
        p_project_id
    );

    v_project :=
        private.require_active_project(
            p_project_id
        );

    if p_limit is null
       or p_limit < 1
       or p_limit > 100 then

        raise exception
            'Page size must be between 1 and 100'
            using errcode = '22023';

    end if;

    if p_offset is null
       or p_offset < 0 then

        raise exception
            'Page offset must not be negative'
            using errcode = '22023';

    end if;

    v_search :=
        nullif(
            btrim(p_search),
            ''
        );

    if length(v_search) > 250 then

        raise exception
            'Search text exceeds 250 characters'
            using errcode = '22023';

    end if;


    with eligible_users as (

        select
            p.id,
            p.full_name,
            p.role,
            p.department,
            p.designation,
            p.avatar_path

        from public.profiles p

        where p.is_active = true

          and p.role in (
              'project_manager',
              'technical_evaluation_team'
          )

          and p.id <>
              v_project.project_manager_id

          and not exists (

              select 1
              from public.project_members m

              where m.project_id = p_project_id
                and m.user_id = p.id
                and m.is_active = true

          )

          and (

              v_search is null

              or strpos(
                  lower(p.full_name),
                  lower(v_search)
              ) > 0

              or strpos(
                  lower(coalesce(p.department, '')),
                  lower(v_search)
              ) > 0

              or strpos(
                  lower(coalesce(p.designation, '')),
                  lower(v_search)
              ) > 0

          )

    ),

    paginated_users as (

        select *
        from eligible_users

        order by full_name, id

        limit p_limit
        offset p_offset

    )

    select

        (
            select count(*)
            from eligible_users
        ),

        (
            select coalesce(

                jsonb_agg(
                    to_jsonb(u)
                    order by u.full_name, u.id
                ),

                '[]'::jsonb

            )
            from paginated_users u
        )

    into v_total, v_users;


    return jsonb_build_object(

        'project_id', p_project_id,
        'users', v_users,
        'total_count', v_total,
        'limit', p_limit,
        'offset', p_offset

    );

end;
$$;


create function public.assign_project_member(
    p_project_id uuid,
    p_member_user_id uuid,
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

    v_project public.projects%rowtype;
    v_profile public.profiles%rowtype;
    v_existing public.project_members%rowtype;
    v_result public.project_members%rowtype;

    v_has_membership boolean;
    v_reactivated boolean := false;

    v_previous_reason text;

begin

    -- Authorization and project mutation lock.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    v_project :=
        private.require_active_project(
            p_project_id
        );


    -- Validate concurrency snapshot.

    perform private.validate_project_team_snapshot(
        p_project_id,
        p_expected_snapshot_token
    );


    -- Validate target account.

    if p_member_user_id is null then

        raise exception
            'Member user identifier is required'
            using errcode = '22023';

    end if;

    if p_member_user_id =
       v_project.project_manager_id then

        raise exception
            'The project owner already has project access'
            using errcode = '22023';

    end if;

    select p.*
    into v_profile
    from public.profiles p
    where p.id = p_member_user_id
    for share;

    if not found then

        raise exception
            'Selected user does not exist'
            using errcode = '22023';

    end if;

    if v_profile.is_active
       is distinct from true then

        raise exception
            'Inactive users cannot be assigned'
            using errcode = '22023';

    end if;

    if v_profile.role not in (
        'project_manager',
        'technical_evaluation_team'
    ) then

        raise exception
            'Selected user has an unsupported role'
            using errcode = '22023';

    end if;


    -- Locate existing membership.

    select m.*
    into v_existing
    from public.project_members m
    where m.project_id = p_project_id
      and m.user_id = p_member_user_id
    for update;

    v_has_membership := found;


    if v_has_membership
       and v_existing.is_active then

        raise exception
            'User is already an active project member'
            using errcode = '23505';

    end if;


    -- Prepare Audit History context.

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(

        coalesce(
            nullif(btrim(p_reason), ''),

            case
                when v_has_membership
                    then 'Project member reassigned'
                else 'Project member assigned'
            end
        )

    );


    -- Reactivate existing membership.

    if v_has_membership then

        update public.project_members

        set
            is_active = true,
            assigned_by = v_user_id,
            assigned_at = clock_timestamp(),
            removed_at = null,
            removed_by = null

        where id = v_existing.id

        returning *
        into v_result;

        v_reactivated := true;


    -- Create first-time membership.

    else

        insert into public.project_members (

            project_id,
            user_id,
            assigned_by,
            assigned_at,
            is_active

        )
        values (

            p_project_id,
            p_member_user_id,
            v_user_id,
            clock_timestamp(),
            true

        )

        returning *
        into v_result;

    end if;


    -- Restore Audit History context.

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- Return membership and refreshed token.

    return jsonb_build_object(

        'project_id', p_project_id,
        'membership_id', v_result.id,
        'user_id', v_result.user_id,
        'full_name', v_profile.full_name,
        'role', v_profile.role,
        'is_active', v_result.is_active,
        'assigned_at', v_result.assigned_at,
        'assigned_by', v_result.assigned_by,
        'reactivated', v_reactivated,

        'snapshot_token',
            private.get_project_team_snapshot(
                p_project_id
            )

    );

end;
$$;


create function public.remove_project_member(
    p_project_id uuid,
    p_member_user_id uuid,
    p_expected_snapshot_token text,
    p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare

    v_user_id uuid;

    v_project public.projects%rowtype;
    v_existing public.project_members%rowtype;
    v_result public.project_members%rowtype;

    v_owned_activity_count bigint;

    v_reason text;
    v_previous_reason text;

begin

    -- Authorization and project mutation lock.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    v_project :=
        private.require_active_project(
            p_project_id
        );


    -- Validate mandatory removal reason.

    v_reason :=
        private.require_deletion_reason(
            p_reason
        );


    -- Validate concurrency snapshot.

    perform private.validate_project_team_snapshot(
        p_project_id,
        p_expected_snapshot_token
    );


    -- Protect project owner and current user.

    if p_member_user_id is null then

        raise exception
            'Member user identifier is required'
            using errcode = '22023';

    end if;

    if p_member_user_id =
       v_project.project_manager_id then

        raise exception
            'The project owner cannot be removed'
            using errcode = '22023';

    end if;

    if p_member_user_id = v_user_id then

        raise exception
            'You cannot remove your own project membership'
            using errcode = '22023';

    end if;


    -- Retrieve active membership.

    select m.*
    into v_existing

    from public.project_members m

    where m.project_id = p_project_id
      and m.user_id = p_member_user_id
      and m.is_active = true

    for update;

    if not found then

        raise exception
            'Active project membership not found'
            using errcode = '22023';

    end if;


    -- Prevent orphaned activity ownership.

    select count(*)
    into v_owned_activity_count

    from public.activities a

    where a.project_id = p_project_id
      and a.owner_id = p_member_user_id
      and a.is_deleted = false;

    if v_owned_activity_count > 0 then

        raise exception
            'Member owns % non-deleted activities. Reassign or clear activity ownership before removing the member',
            v_owned_activity_count

            using errcode = '22023';

    end if;


    -- Prepare Audit History context.

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(
        v_reason
    );


    -- Deactivate membership.

    update public.project_members

    set
        is_active = false,
        removed_at = clock_timestamp(),
        removed_by = v_user_id

    where id = v_existing.id

    returning *
    into v_result;


    -- Restore Audit History context.

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- Return removal information.

    return jsonb_build_object(

        'project_id', p_project_id,
        'membership_id', v_result.id,
        'user_id', v_result.user_id,
        'is_active', v_result.is_active,
        'removed_at', v_result.removed_at,
        'removed_by', v_result.removed_by,
        'removal_reason', v_reason,

        'snapshot_token',
            private.get_project_team_snapshot(
                p_project_id
            )

    );

end;
$$;

-- Team snapshot helpers

revoke all on function
    private.get_project_team_snapshot(uuid)
from public, anon, authenticated;

revoke all on function
    private.validate_project_team_snapshot(uuid, text)
from public, anon, authenticated;


-- Team retrieval

revoke all on function
    public.get_project_team(uuid)
from public, anon, authenticated;

revoke all on function
    public.get_assignable_project_users(
        uuid, text, integer, integer
    )
from public, anon, authenticated;


-- Team mutations

revoke all on function
    public.assign_project_member(
        uuid, uuid, text, text
    )
from public, anon, authenticated;

revoke all on function
    public.remove_project_member(
        uuid, uuid, text, text
    )
from public, anon, authenticated;


-- Function documentation

comment on function public.get_project_team(uuid)
is 'Returns authorized project team information and a management snapshot token for authorized project managers.';

comment on function public.get_assignable_project_users(
    uuid, text, integer, integer
)
is 'Returns active eligible PM and TET accounts with search and pagination.';

comment on function public.assign_project_member(
    uuid, uuid, text, text
)
is 'Atomic project member assignment or reactivation with role validation, optimistic concurrency and Audit History.';

comment on function public.remove_project_member(
    uuid, uuid, text, text
)
is 'Atomic project membership deactivation with mandatory reason, activity ownership protection, optimistic concurrency and Audit History.';