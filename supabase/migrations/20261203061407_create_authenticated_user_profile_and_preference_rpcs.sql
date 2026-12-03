
-- ============================================================
-- Authenticated user profiles and personal preferences
-- ============================================================


-- 1. Internal current-user profile formatter.
--
-- Return only the authenticated user's own information.
-- Application role and account status come from profiles.

create function private.get_current_user_profile_data()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
    v_user_id uuid;
    v_result jsonb;
begin

    v_user_id := private.require_active_user();

    select jsonb_build_object(

        'id', p.id,

        'email', u.email,

        'full_name', p.full_name,

        'role', p.role,

        'department', p.department,

        'designation', p.designation,

        'phone', p.phone,

        'avatar_path', p.avatar_path,

        'is_active', p.is_active,

        'created_at', p.created_at,

        'updated_at', p.updated_at

    )
    into strict v_result

    from public.profiles p

    join auth.users u
        on u.id = p.id

    where p.id = v_user_id
      and p.is_active;

    return v_result;

end;
$function$;


-- 2. Retrieve the authenticated user's profile.

create function public.get_my_profile()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $function$

    select private.get_current_user_profile_data();

$function$;


-- 3. Update permitted personal profile fields.
--
-- Only full_name and phone may be modified.
-- All other fields are explicitly protected.

create function public.update_my_profile(
    p_changes jsonb,
    p_expected_updated_at timestamptz
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;

    v_profile public.profiles;

    v_full_name text;

    v_phone text;

    v_key text;

begin

    v_user_id := private.require_active_user();


    perform private.require_json_object(
        p_changes,
        'Profile changes'
    );


    for v_key in

        select jsonb_object_keys(p_changes)

    loop

        if v_key not in ('full_name', 'phone') then

            raise exception
                using
                    errcode = '22023',
                    message = format(
                        'Profile field cannot be modified: %s',
                        v_key
                    );

        end if;

    end loop;


    select p.*

    into strict v_profile

    from public.profiles p

    where p.id = v_user_id

    for update;


    if not v_profile.is_active then

        raise exception
            using
                errcode = '42501',
                message = 'Application account is inactive';

    end if;


    if p_expected_updated_at is null then

        raise exception
            using
                errcode = '22023',
                message = 'Profile revision timestamp is required';

    end if;


    if v_profile.updated_at
        is distinct from p_expected_updated_at

    then

        raise exception
            using
                errcode = '40001',
                message =
                    'Profile changed. Refresh before updating.';

    end if;


    v_full_name := v_profile.full_name;

    v_phone := v_profile.phone;


    if p_changes ? 'full_name' then

        if jsonb_typeof(p_changes -> 'full_name')
            is distinct from 'string'

        then

            raise exception
                using
                    errcode = '22023',
                    message = 'Full name must be a string';

        end if;


        v_full_name :=
            private.require_record_name(
                p_changes ->> 'full_name'
            );

    end if;


    if p_changes ? 'phone' then

        if jsonb_typeof(p_changes -> 'phone')
            not in ('string', 'null')

        then

            raise exception
                using
                    errcode = '22023',
                    message = 'Phone must be a string or null';

        end if;


        v_phone := nullif(

            btrim(p_changes ->> 'phone'),

            ''

        );


        if length(v_phone) > 50 then

            raise exception
                using
                    errcode = '22023',
                    message = 'Phone exceeds 50 characters';

        end if;

    end if;


    -- Avoid unnecessary writes.

    if v_full_name is not distinct from v_profile.full_name

       and v_phone is not distinct from v_profile.phone

    then

        return private.get_current_user_profile_data();

    end if;


    update public.profiles

    set

        full_name = v_full_name,

        phone = v_phone

    where id = v_user_id;


    return private.get_current_user_profile_data();

end;
$function$;


-- 4. Retrieve personal application preferences.
--
-- Missing preference rows return application defaults.
-- Read operations do not create database records.

create function public.get_my_preferences()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;

    v_preferences public.user_preferences;

begin

    v_user_id := private.require_active_user();


    select p.*

    into v_preferences

    from public.user_preferences p

    where p.user_id = v_user_id;


    if not found then

        return jsonb_build_object(

            'user_id', v_user_id,

            'theme', 'system',

            'project_view', 'grid',

            'sidebar_collapsed', false,

            'deadline_popups_enabled', true,

            'reduced_motion', false,

            'page_size', 12,

            'is_persisted', false,

            'created_at', null,

            'updated_at', null

        );

    end if;


    return jsonb_build_object(

        'user_id', v_preferences.user_id,

        'theme', v_preferences.theme,

        'project_view', v_preferences.project_view,

        'sidebar_collapsed',
            v_preferences.sidebar_collapsed,

        'deadline_popups_enabled',
            v_preferences.deadline_popups_enabled,

        'reduced_motion',
            v_preferences.reduced_motion,

        'page_size', v_preferences.page_size,

        'is_persisted', true,

        'created_at', v_preferences.created_at,

        'updated_at', v_preferences.updated_at

    );

end;
$function$;


-- 5. Update authenticated user's preferences.
--
-- Only explicitly supported keys are accepted.
-- Missing fields preserve their current values.
-- Concurrent updates to different fields are serialized
-- through the preference row.

create function public.update_my_preferences(
    p_changes jsonb
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;

    v_preferences public.user_preferences;

    v_new public.user_preferences;

    v_key text;

    v_page_size numeric;

begin

    v_user_id := private.require_active_user();


    perform private.require_json_object(
        p_changes,
        'Preference changes'
    );


    -- Validate all supplied fields before writing.

    for v_key in

        select jsonb_object_keys(p_changes)

    loop

        case v_key

            when 'theme' then

                if jsonb_typeof(
                    p_changes -> v_key
                ) is distinct from 'string'

                or p_changes ->> v_key
                    not in ('light', 'dark', 'system')

                then

                    raise exception
                        using
                            errcode = '22023',
                            message = 'Invalid theme preference';

                end if;


            when 'project_view' then

                if jsonb_typeof(
                    p_changes -> v_key
                ) is distinct from 'string'

                or p_changes ->> v_key
                    not in ('grid', 'list')

                then

                    raise exception
                        using
                            errcode = '22023',
                            message = 'Invalid project view';

                end if;


            when 'sidebar_collapsed',
                 'deadline_popups_enabled',
                 'reduced_motion'

            then

                if jsonb_typeof(
                    p_changes -> v_key
                ) is distinct from 'boolean'

                then

                    raise exception
                        using
                            errcode = '22023',
                            message = format(
                                'Preference %s must be boolean',
                                v_key
                            );

                end if;


            when 'page_size' then

                if jsonb_typeof(
                    p_changes -> v_key
                ) is distinct from 'number'

                then

                    raise exception
                        using
                            errcode = '22023',
                            message = 'Page size must be numeric';

                end if;


                v_page_size :=
                    (p_changes ->> v_key)::numeric;


                if v_page_size not in (12, 24, 48) then

                    raise exception
                        using
                            errcode = '22023',
                            message =
                                'Page size must be 12, 24 or 48';

                end if;


            else

                raise exception
                    using
                        errcode = '22023',
                        message = format(
                            'Unsupported preference: %s',
                            v_key
                        );

        end case;

    end loop;


    -- Empty changes do not create a preference row.

    if p_changes = '{}'::jsonb then

        return public.get_my_preferences();

    end if;


    -- Initialize preferences only when required.

    insert into public.user_preferences (
        user_id
    )

    values (
        v_user_id
    )

    on conflict (user_id)
    do nothing;


    -- Serialize concurrent preference updates.

    select p.*

    into strict v_preferences

    from public.user_preferences p

    where p.user_id = v_user_id

    for update;


    -- Revalidate active account after acquiring the lock.

    perform private.require_active_user();


    -- Merge only validated keys.
    --
    -- jsonb_populate_record preserves existing values
    -- for fields not present in p_changes.

    v_new := jsonb_populate_record(
        v_preferences,
        p_changes
    );


    if v_new.theme
        is not distinct from v_preferences.theme

    and v_new.project_view
        is not distinct from v_preferences.project_view

    and v_new.sidebar_collapsed
        is not distinct from v_preferences.sidebar_collapsed

    and v_new.deadline_popups_enabled
        is not distinct from v_preferences.deadline_popups_enabled

    and v_new.reduced_motion
        is not distinct from v_preferences.reduced_motion

    and v_new.page_size
        is not distinct from v_preferences.page_size

    then

        return public.get_my_preferences();

    end if;


    update public.user_preferences

    set

        theme = v_new.theme,

        project_view = v_new.project_view,

        sidebar_collapsed = v_new.sidebar_collapsed,

        deadline_popups_enabled =
            v_new.deadline_popups_enabled,

        reduced_motion = v_new.reduced_motion,

        page_size = v_new.page_size

    where user_id = v_user_id;


    return public.get_my_preferences();

end;
$function$;


-- 6. Application session initialization RPC.
--
-- The frontend calls this after authentication and
-- when restoring an existing authenticated session.

create function public.get_current_user_context()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_profile jsonb;

    v_preferences jsonb;

    v_is_pm boolean;

begin

    v_profile :=
        private.get_current_user_profile_data();


    v_preferences :=
        public.get_my_preferences();


    v_is_pm :=
        v_profile ->> 'role' = 'project_manager';


    return jsonb_build_object(

        'is_authenticated', true,

        'has_application_access', true,

        'user_id', v_profile ->> 'id',

        'role', v_profile ->> 'role',

        'profile', v_profile,

        'preferences', v_preferences,

        'permissions', jsonb_build_object(

            'can_create_projects', v_is_pm,

            'can_manage_assigned_projects', v_is_pm,

            'can_generate_project_reports', v_is_pm,

            'can_view_assigned_projects', true,

            'can_view_authorized_reports', true,

            'can_update_own_profile', true,

            'can_update_own_preferences', true,

            'is_project_read_only', not v_is_pm

        )

    );

end;
$function$;


-- 7. Keep the existing deadline preference API
-- consistent with the personal preferences API.
--
-- Preserve existing RPC signatures and return types.
-- Both APIs continue using public.user_preferences.


-- 8. Explicitly restrict internal helper execution.

revoke all on function
    private.get_current_user_profile_data()
from public, anon, authenticated;


-- 9. Remove implicit or inherited PUBLIC grants
-- from the approved account RPCs.

revoke all on function
    public.get_my_profile()
from public, anon, authenticated;

revoke all on function
    public.update_my_profile(jsonb, timestamptz)
from public, anon, authenticated;

revoke all on function
    public.get_my_preferences()
from public, anon, authenticated;

revoke all on function
    public.update_my_preferences(jsonb)
from public, anon, authenticated;

revoke all on function
    public.get_current_user_context()
from public, anon, authenticated;

revoke all on function
    public.get_deadline_notification_preference()
from public, anon, authenticated;

revoke all on function
    public.update_deadline_notification_preference(boolean)
from public, anon, authenticated;


-- 10. Approved authenticated account RPC allowlist.

grant execute on function
    public.get_my_profile()
to authenticated;

grant execute on function
    public.update_my_profile(jsonb, timestamptz)
to authenticated;

grant execute on function
    public.get_my_preferences()
to authenticated;

grant execute on function
    public.update_my_preferences(jsonb)
to authenticated;

grant execute on function
    public.get_current_user_context()
to authenticated;

grant execute on function
    public.get_deadline_notification_preference()
to authenticated;

grant execute on function
    public.update_deadline_notification_preference(boolean)
to authenticated;


-- 11. Document the session initialization contract.

comment on function public.get_current_user_context() is

    'Authenticated PMS session initialization. Requires an active application profile. Role capabilities do not replace project-specific authorization.';


comment on function public.update_my_profile(jsonb, timestamptz) is

    'Updates only the authenticated user full name and phone. Application role and administrative profile fields are protected.';


comment on function public.update_my_preferences(jsonb) is

    'Updates validated personal preferences for the authenticated user only.';
