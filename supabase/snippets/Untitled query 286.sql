
BEGIN;

DO $test$
DECLARE

    v_pm uuid;

    v_project_overdue uuid;
    v_project_today uuid;
    v_project_soon uuid;
    v_project_future uuid;

    v_today date := private.application_today();

    v_result jsonb;
    v_settings jsonb;

    v_case record;
    v_project uuid;

BEGIN

    SELECT p.id INTO STRICT v_pm

    FROM public.profiles p

    JOIN auth.users u
        ON u.id = p.id

    WHERE u.email = 'pm.test@example.com'

      AND p.is_active = true

      AND p.role = 'project_manager';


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


    -- Enable personal deadline notifications.

    PERFORM
        public.update_deadline_notification_preference(
            true
        );


    -- Create four temporary projects.

    FOR v_case IN

        SELECT *

        FROM (

            VALUES

                ('Overdue Project', -3),

                ('Due Today Project', 0),

                ('Due Soon Project', 5),

                ('Future Project', 30)

        ) AS cases(project_name, deadline_offset)

    LOOP

        v_project := public.create_project(

            jsonb_build_object(

                'project', jsonb_build_object(

                    'project_code',

                        'REMINDER-TEST-' ||
                        gen_random_uuid()::text,

                    'name',
                        v_case.project_name,

                    'status',
                        'in_progress',

                    'planned_start_date',
                        v_today - 30,

                    'planned_completion_date',
                        v_today + v_case.deadline_offset

                ),

                'reminder_settings',

                    jsonb_build_object(

                        'is_enabled', true,

                        'reminder_days', 7,

                        'notify_due_soon', true,

                        'notify_due_today', true,

                        'notify_overdue', true

                    )

            )

        );


        CASE v_case.deadline_offset

            WHEN -3 THEN
                v_project_overdue := v_project;

            WHEN 0 THEN
                v_project_today := v_project;

            WHEN 5 THEN
                v_project_soon := v_project;

            WHEN 30 THEN
                v_project_future := v_project;

        END CASE;

    END LOOP;


    SET CONSTRAINTS ALL IMMEDIATE;


    -- TEST 01: Notification classification.

    v_result :=
        public.get_deadline_notifications(100);


    IF NOT EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_result -> 'notifications'
        ) n(value)

        WHERE n.value ->> 'project_id'
            = v_project_overdue::text

          AND n.value ->> 'notification_type'
            = 'project_overdue'

    ) OR NOT EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_result -> 'notifications'
        ) n(value)

        WHERE n.value ->> 'project_id'
            = v_project_today::text

          AND n.value ->> 'notification_type'
            = 'project_due_today'

    ) OR NOT EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_result -> 'notifications'
        ) n(value)

        WHERE n.value ->> 'project_id'
            = v_project_soon::text

          AND n.value ->> 'notification_type'
            = 'project_due_soon'

    ) OR EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_result -> 'notifications'
        ) n(value)

        WHERE n.value ->> 'project_id'
            = v_project_future::text

    ) THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Notification classification';

    END IF;


    RAISE NOTICE
        'TEST 01 PASS: Deadline classification';


    -- TEST 02: Dismiss overdue notification.

    v_result :=
        public.dismiss_deadline_notification(

            v_project_overdue,

            'project_overdue',

            v_today

        );


    IF (v_result ->> 'dismissed')::boolean
        IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Notification dismissal';

    END IF;


    v_result :=
        public.get_deadline_notifications(100);


    IF EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_result -> 'notifications'
        ) n(value)

        WHERE n.value ->> 'project_id'
            = v_project_overdue::text

    ) THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Dismissed notification returned';

    END IF;


    RAISE NOTICE
        'TEST 02 PASS: Dismissal persisted';


    -- TEST 03: Change project reminder period.

    v_settings :=
        public.get_project_reminder_settings(
            v_project_future
        );


    PERFORM public.update_project_reminder_settings(

        v_project_future,

        true,

        45,

        true,

        true,

        true,

        (v_settings ->> 'updated_at')::timestamptz,

        'Reminder verification: change period'

    );


    v_result :=
        public.get_deadline_notifications(100);


    IF NOT EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_result -> 'notifications'
        ) n(value)

        WHERE n.value ->> 'project_id'
            = v_project_future::text

          AND n.value ->> 'notification_type'
            = 'project_due_soon'

    ) THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Reminder period update';

    END IF;


    RAISE NOTICE
        'TEST 03 PASS: Configurable reminder period';


    -- TEST 04: Disable a project's reminders.

    v_settings :=
        public.get_project_reminder_settings(
            v_project_soon
        );


    PERFORM public.update_project_reminder_settings(

        v_project_soon,

        false,

        7,

        true,

        true,

        true,

        (v_settings ->> 'updated_at')::timestamptz,

        'Reminder verification: disable project reminders'

    );


    v_result :=
        public.get_deadline_notifications(100);


    IF EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_result -> 'notifications'
        ) n(value)

        WHERE n.value ->> 'project_id'
            = v_project_soon::text

    ) THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Project reminders disabled';

    END IF;


    RAISE NOTICE
        'TEST 04 PASS: Project reminder preference';


    -- TEST 05: Disable global popup preference.

    PERFORM
        public.update_deadline_notification_preference(
            false
        );


    v_result :=
        public.get_deadline_notifications(100);


    IF (v_result ->> 'popups_enabled')::boolean
        IS DISTINCT FROM false

    OR jsonb_array_length(
        v_result -> 'notifications'
    ) IS DISTINCT FROM 0

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Global popup preference';

    END IF;


    RAISE NOTICE
        'TEST 05 PASS: Global popup preference';


    -- TEST 06: Reminder setting audit history.

    IF NOT EXISTS (

        SELECT 1

        FROM public.audit_logs

        WHERE project_id = v_project_future

          AND action_type = 'reminder_updated'

          AND reason =
                'Reminder verification: change period'

    ) THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Reminder audit missing';

    END IF;


    RAISE NOTICE
        'TEST 06 PASS: Reminder Audit History';


    RAISE NOTICE
        'ALL DEADLINE NOTIFICATION CHECKS PASSED';

END;
$test$;

ROLLBACK;
