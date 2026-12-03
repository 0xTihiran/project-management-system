
BEGIN;


-- Resolve test identities before switching database roles.

DO $setup$
DECLARE
    v_pm uuid;
    v_tet uuid;
    v_inactive uuid;
BEGIN

    SELECT p.id INTO STRICT v_pm
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.is_active
      AND p.role = 'project_manager';


    SELECT p.id INTO STRICT v_tet
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'tet.test@example.com'
      AND p.is_active
      AND p.role = 'technical_evaluation_team';


    SELECT p.id INTO STRICT v_inactive
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'tet.inactive@example.com'
      AND NOT p.is_active;


    PERFORM set_config(
        'pms.test_pm_id',
        v_pm::text,
        true
    );

    PERFORM set_config(
        'pms.test_tet_id',
        v_tet::text,
        true
    );

    PERFORM set_config(
        'pms.test_inactive_id',
        v_inactive::text,
        true
    );


    -- Preserve the TET preference state for isolation checks.

    PERFORM set_config(

        'pms.test_tet_preferences',

        coalesce(

            (
                SELECT to_jsonb(p)::text
                FROM public.user_preferences p
                WHERE p.user_id = v_tet
            ),

            'null'

        ),

        true

    );


    -- Remove the PM preference row temporarily so that
    -- default preference behaviour can be verified.
    -- The final ROLLBACK restores the original state.

    DELETE FROM public.user_preferences
    WHERE user_id = v_pm;

END;
$setup$;


-- Enforce the actual application database role.

SET LOCAL ROLE authenticated;


DO $test$
DECLARE

    v_pm uuid :=
        current_setting('pms.test_pm_id')::uuid;

    v_tet uuid :=
        current_setting('pms.test_tet_id')::uuid;

    v_inactive uuid :=
        current_setting('pms.test_inactive_id')::uuid;

    v_profile jsonb;

    v_preferences jsonb;

    v_context jsonb;

    v_result jsonb;

    v_blocked boolean;

    v_key text;

BEGIN

    IF current_user <> 'authenticated' THEN

        RAISE EXCEPTION
            'Verification must run as authenticated';

    END IF;


    -- Authenticate as Project Manager.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_pm::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_pm,
            'role', 'authenticated'
        )::text,
        true
    );


    -- TEST 01: PM session initialization.

    v_context :=
        public.get_current_user_context();

    IF v_context ->> 'user_id'
        IS DISTINCT FROM v_pm::text

    OR v_context ->> 'role'
        IS DISTINCT FROM 'project_manager'

    OR (
        v_context ->> 'has_application_access'
    )::boolean IS DISTINCT FROM true

    OR (
        v_context #>>
            '{permissions,can_create_projects}'
    )::boolean IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: PM application context';

    END IF;

    RAISE NOTICE
        'TEST 01 PASS: Authenticated PM session';


    -- TEST 02: Default personal preferences.

    v_preferences :=
        public.get_my_preferences();

    IF v_preferences ->> 'theme'
        IS DISTINCT FROM 'system'

    OR v_preferences ->> 'project_view'
        IS DISTINCT FROM 'grid'

    OR (
        v_preferences ->> 'page_size'
    )::integer IS DISTINCT FROM 12

    OR (
        v_preferences ->> 'deadline_popups_enabled'
    )::boolean IS DISTINCT FROM true

    OR (
        v_preferences ->> 'sidebar_collapsed'
    )::boolean IS DISTINCT FROM false

    OR (
        v_preferences ->> 'reduced_motion'
    )::boolean IS DISTINCT FROM false

    OR (
        v_preferences ->> 'is_persisted'
    )::boolean IS DISTINCT FROM false

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Default preferences';

    END IF;

    RAISE NOTICE
        'TEST 02 PASS: Default personal preferences';


    -- TEST 03: Persist and merge personal preferences.

    v_preferences :=
        public.update_my_preferences(

            jsonb_build_object(

                'theme', 'dark',

                'project_view', 'list',

                'sidebar_collapsed', true,

                'deadline_popups_enabled', false,

                'reduced_motion', true,

                'page_size', 24

            )

        );


    v_preferences :=
        public.update_my_preferences(
            '{"page_size":48}'::jsonb
        );


    IF v_preferences ->> 'theme'
        IS DISTINCT FROM 'dark'

    OR v_preferences ->> 'project_view'
        IS DISTINCT FROM 'list'

    OR (
        v_preferences ->> 'page_size'
    )::integer IS DISTINCT FROM 48

    OR (
        v_preferences ->> 'sidebar_collapsed'
    )::boolean IS DISTINCT FROM true

    OR (
        v_preferences ->> 'reduced_motion'
    )::boolean IS DISTINCT FROM true

    OR (
        v_preferences ->> 'deadline_popups_enabled'
    )::boolean IS DISTINCT FROM false

    OR (
        v_preferences ->> 'is_persisted'
    )::boolean IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Preference persistence';

    END IF;

    RAISE NOTICE
        'TEST 03 PASS: Preference persistence and partial updates';


    -- TEST 04: Invalid preference protection.

    v_blocked := false;

    BEGIN

        PERFORM public.update_my_preferences(
            '{"theme":"invalid","page_size":999}'::jsonb
        );

    EXCEPTION
        WHEN SQLSTATE '22023' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Invalid preferences accepted';

    END IF;


    v_blocked := false;

    BEGIN

        PERFORM public.update_my_preferences(
            jsonb_build_object(
                'user_id', v_tet,
                'theme', 'light'
            )
        );

    EXCEPTION
        WHEN SQLSTATE '22023' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Preference ownership modification';

    END IF;


    IF public.get_my_preferences()
        IS DISTINCT FROM v_preferences

    THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Invalid update changed preferences';

    END IF;

    RAISE NOTICE
        'TEST 04 PASS: Preference validation and ownership';


    -- TEST 05: Personal profile update.

    v_profile := public.get_my_profile();

    v_result :=
        public.update_my_profile(

            jsonb_build_object(

                'full_name',
                    'Temporary PM Profile Verification',

                'phone',
                    '+94 77 123 4567'

            ),

            (v_profile ->> 'updated_at')::timestamptz

        );


    IF v_result ->> 'full_name'
        IS DISTINCT FROM
            'Temporary PM Profile Verification'

    OR v_result ->> 'phone'
        IS DISTINCT FROM '+94 77 123 4567'

    OR v_result ->> 'role'
        IS DISTINCT FROM 'project_manager'

    OR v_result ->> 'id'
        IS DISTINCT FROM v_pm::text

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Personal profile update';

    END IF;

    v_profile := v_result;

    RAISE NOTICE
        'TEST 05 PASS: Secure personal profile update';


    -- TEST 06: Administrative profile fields protected.

    FOREACH v_key IN ARRAY ARRAY[

        'id',

        'role',

        'is_active',

        'department',

        'designation',

        'email',

        'avatar_path',

        'created_at',

        'updated_at'

    ]
    LOOP

        v_blocked := false;

        BEGIN

            PERFORM public.update_my_profile(

                jsonb_build_object(
                    v_key,
                    'unauthorized'
                ),

                (v_profile ->> 'updated_at')::timestamptz

            );

        EXCEPTION
            WHEN SQLSTATE '22023' THEN
                v_blocked := true;
        END;

        IF NOT v_blocked THEN

            RAISE EXCEPTION
                'TEST 06 FAIL: Protected field %',
                v_key;

        END IF;

    END LOOP;

    RAISE NOTICE
        'TEST 06 PASS: Role and administrative field protection';


    -- TEST 07: Profile concurrency protection.

    v_blocked := false;

    BEGIN

        PERFORM public.update_my_profile(

            '{"full_name":"Stale profile update"}'::jsonb,

            (
                v_profile ->> 'updated_at'
            )::timestamptz - interval '1 second'

        );

    EXCEPTION
        WHEN SQLSTATE '40001' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Stale profile update accepted';

    END IF;

    RAISE NOTICE
        'TEST 07 PASS: Profile concurrency protection';


    -- TEST 08: Existing notification preference API.

    PERFORM
        public.update_deadline_notification_preference(
            true
        );

    v_preferences :=
        public.get_my_preferences();

    IF (
        v_preferences ->> 'deadline_popups_enabled'
    )::boolean IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: Notification preference synchronization';

    END IF;

    PERFORM public.get_deadline_notification_preference();

    RAISE NOTICE
        'TEST 08 PASS: Notification preference compatibility';


    -- TEST 09: TET session and personal preferences.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_tet::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_tet,
            'role', 'authenticated'
        )::text,
        true
    );


    v_context :=
        public.get_current_user_context();

    IF v_context ->> 'user_id'
        IS DISTINCT FROM v_tet::text

    OR v_context ->> 'role'
        IS DISTINCT FROM 'technical_evaluation_team'

    OR (
        v_context #>>
            '{permissions,can_create_projects}'
    )::boolean IS DISTINCT FROM false

    OR (
        v_context #>>
            '{permissions,is_project_read_only}'
    )::boolean IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: TET session permissions';

    END IF;


    -- Attempted PM updates must not affect TET preferences.

    v_preferences :=
        public.get_my_preferences();

    IF v_preferences ->> 'user_id'
        IS DISTINCT FROM v_tet::text

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: TET preference ownership';

    END IF;


    v_preferences :=
        public.update_my_preferences(
            '{"theme":"light"}'::jsonb
        );

    IF v_preferences ->> 'theme'
        IS DISTINCT FROM 'light'

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: TET personal preference update';

    END IF;

    RAISE NOTICE
        'TEST 09 PASS: TET session and personal preferences';


    -- TEST 10: Direct table access remains prohibited.

    v_blocked := false;

    BEGIN

        PERFORM 1 FROM public.profiles LIMIT 1;

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Direct profile access permitted';

    END IF;


    v_blocked := false;

    BEGIN

        UPDATE public.user_preferences

        SET theme = 'dark'

        WHERE user_id = v_pm;

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Direct preference mutation permitted';

    END IF;


    IF has_function_privilege(

        current_user,

        'public.create_project(jsonb)',

        'EXECUTE'

    ) THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Premature project RPC grant';

    END IF;

    RAISE NOTICE
        'TEST 10 PASS: Actual database role enforcement';


    -- TEST 11: Inactive and missing application profiles.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_inactive::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_inactive,
            'role', 'authenticated'
        )::text,
        true
    );


    v_blocked := false;

    BEGIN

        PERFORM public.get_current_user_context();

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 11 FAIL: Inactive account access';

    END IF;


    PERFORM set_config(
        'request.jwt.claim.sub',
        '00000000-0000-0000-0000-000000000000',
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        '{"sub":"00000000-0000-0000-0000-000000000000",
          "role":"authenticated"}',
        true
    );


    v_blocked := false;

    BEGIN

        PERFORM public.get_current_user_context();

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_blocked := true;
    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 11 FAIL: Missing profile access';

    END IF;

    RAISE NOTICE
        'TEST 11 PASS: Inactive and missing profile restrictions';

END;
$test$;


RESET ROLE;


-- TEST 12: Anonymous access restrictions and final isolation.

DO $final$
DECLARE

    v_signature text;

    v_pm uuid :=
        current_setting('pms.test_pm_id')::uuid;

    v_tet uuid :=
        current_setting('pms.test_tet_id')::uuid;

BEGIN

    FOREACH v_signature IN ARRAY ARRAY[

        'public.get_current_user_context()',

        'public.get_my_profile()',

        'public.update_my_profile(jsonb,timestamptz)',

        'public.get_my_preferences()',

        'public.update_my_preferences(jsonb)',

        'public.get_deadline_notification_preference()',

        'public.update_deadline_notification_preference(boolean)'

    ]
    LOOP

        IF has_function_privilege(
            'anon',
            v_signature,
            'EXECUTE'
        )

        OR NOT has_function_privilege(
            'authenticated',
            v_signature,
            'EXECUTE'
        )

        THEN

            RAISE EXCEPTION
                'TEST 12 FAIL: RPC privileges for %',
                v_signature;

        END IF;

    END LOOP;


    IF NOT EXISTS (

        SELECT 1
        FROM public.user_preferences
        WHERE user_id = v_pm
          AND theme = 'dark'
          AND project_view = 'list'
          AND page_size = 48

    )

    OR NOT EXISTS (

        SELECT 1
        FROM public.user_preferences
        WHERE user_id = v_tet
          AND theme = 'light'

    )

    THEN

        RAISE EXCEPTION
            'TEST 12 FAIL: Cross-user preference isolation';

    END IF;


    IF has_function_privilege(

        'authenticated',

        'private.get_current_user_profile_data()',

        'EXECUTE'

    )

    THEN

        RAISE EXCEPTION
            'TEST 12 FAIL: Private helper execution';

    END IF;


    RAISE NOTICE
        'TEST 12 PASS: Anonymous restrictions and user isolation';


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 12 USER PROFILE AND PREFERENCE CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$final$;


ROLLBACK;
