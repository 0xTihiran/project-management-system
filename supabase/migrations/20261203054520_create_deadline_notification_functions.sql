
-- ============================================================
-- Project deadline reminder notifications
-- Main project deadlines only.
-- ============================================================


-- 1. Central notification eligibility function.

create function private.get_eligible_deadline_notifications()
returns table (
    project_id uuid,
    project_code text,
    project_name text,
    priority public.priority_level,
    status public.project_status,
    planned_completion_date date,
    progress numeric,
    days_remaining integer,
    notification_type public.notification_type,
    notification_date date,
    reminder_days integer
)
language sql
stable
security definer
set search_path = ''
as $function$

    with candidates as materialized (

        select

            p.id as project_id,
            p.project_code,
            p.name as project_name,
            p.priority,
            p.status,
            p.planned_completion_date,

            private.calculate_days_remaining(
                p.planned_completion_date
            ) as days_remaining,

            coalesce(r.reminder_days, 7)
                as reminder_days,

            coalesce(r.notify_due_soon, true)
                as notify_due_soon,

            coalesce(r.notify_due_today, true)
                as notify_due_today,

            coalesce(r.notify_overdue, true)
                as notify_overdue

        from public.projects p

        left join public.project_reminder_settings r
            on r.project_id = p.id

        where p.is_deleted = false

          and p.status not in (
              'completed',
              'cancelled'
          )

          and coalesce(r.is_enabled, true)

          and private.can_access_project(p.id)

    ),

    eligible as (

        select

            c.*,

            case

                when c.days_remaining < 0
                 and c.notify_overdue

                then
                    'project_overdue'
                        ::public.notification_type

                when c.days_remaining = 0
                 and c.notify_due_today

                then
                    'project_due_today'
                        ::public.notification_type

                when c.days_remaining > 0
                 and c.days_remaining <= c.reminder_days
                 and c.notify_due_soon

                then
                    'project_due_soon'
                        ::public.notification_type

                else null

            end as notification_type

        from candidates c

    )

    select

        e.project_id,
        e.project_code,
        e.project_name,
        e.priority,
        e.status,
        e.planned_completion_date,

        private.calculate_project_progress(
            e.project_id
        ),

        e.days_remaining,
        e.notification_type,

        private.application_today(),

        e.reminder_days

    from eligible e

    where e.notification_type is not null;

$function$;


-- 2. Retrieve project reminder settings.

create function public.get_project_reminder_settings(
    p_project_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;

    v_settings public.project_reminder_settings;

begin

    v_user_id := private.require_active_user();

    if not private.can_access_project(p_project_id)
    then

        raise exception
            using
                errcode = '42501',
                message = 'Project access denied';

    end if;

    perform private.require_active_project(
        p_project_id
    );

    select r.*
    into v_settings
    from public.project_reminder_settings r
    where r.project_id = p_project_id;

    return jsonb_build_object(

        'project_id', p_project_id,

        'is_enabled',
            coalesce(v_settings.is_enabled, true),

        'reminder_days',
            coalesce(v_settings.reminder_days, 7),

        'notify_due_soon',
            coalesce(v_settings.notify_due_soon, true),

        'notify_due_today',
            coalesce(v_settings.notify_due_today, true),

        'notify_overdue',
            coalesce(v_settings.notify_overdue, true),

        'updated_at',
            v_settings.updated_at,

        'can_manage_settings',
            private.can_manage_project(p_project_id)

    );

end;
$function$;


-- 3. Update project reminder settings.

create function public.update_project_reminder_settings(
    p_project_id uuid,
    p_is_enabled boolean,
    p_reminder_days integer,
    p_notify_due_soon boolean,
    p_notify_due_today boolean,
    p_notify_overdue boolean,
    p_expected_updated_at timestamptz,
    p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;

    v_settings public.project_reminder_settings;

    v_exists boolean;

    v_previous_reason text;
    v_reason text;

begin

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    -- Validate all submitted settings.

    if p_is_enabled is null

    or p_notify_due_soon is null

    or p_notify_due_today is null

    or p_notify_overdue is null

    or p_reminder_days is null

    or p_reminder_days not between 1 and 365

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid project reminder settings';

    end if;


    select r.*
    into v_settings
    from public.project_reminder_settings r
    where r.project_id = p_project_id
    for update;

    v_exists := found;


    -- Optimistic concurrency validation.

    if v_settings.updated_at
        is distinct from p_expected_updated_at

    then

        raise exception
            using
                errcode = '40001',
                message =
                    'Reminder settings have changed. Refresh and try again.';

    end if;


    -- Identical settings require no mutation.

    if v_exists

    and v_settings.is_enabled
        is not distinct from p_is_enabled

    and v_settings.reminder_days
        is not distinct from p_reminder_days

    and v_settings.notify_due_soon
        is not distinct from p_notify_due_soon

    and v_settings.notify_due_today
        is not distinct from p_notify_due_today

    and v_settings.notify_overdue
        is not distinct from p_notify_overdue

    then

        return
            public.get_project_reminder_settings(
                p_project_id
            )
            || jsonb_build_object(
                'changed', false
            );

    end if;


    -- Audit context.

    v_previous_reason :=
        private.get_audit_reason();

    v_reason := coalesce(

        nullif(btrim(p_reason), ''),

        'Project reminder settings updated'

    );

    perform private.set_audit_reason(v_reason);


    -- Create or update settings.

    insert into public.project_reminder_settings (

        project_id,
        is_enabled,
        reminder_days,
        notify_due_soon,
        notify_due_today,
        notify_overdue,
        updated_by

    )

    values (

        p_project_id,
        p_is_enabled,
        p_reminder_days,
        p_notify_due_soon,
        p_notify_due_today,
        p_notify_overdue,
        v_user_id

    )

    on conflict (project_id)

    do update set

        is_enabled =
            excluded.is_enabled,

        reminder_days =
            excluded.reminder_days,

        notify_due_soon =
            excluded.notify_due_soon,

        notify_due_today =
            excluded.notify_due_today,

        notify_overdue =
            excluded.notify_overdue,

        updated_by =
            excluded.updated_by;


    perform private.set_audit_reason(
        v_previous_reason
    );


    return

        public.get_project_reminder_settings(
            p_project_id
        )

        || jsonb_build_object(
            'changed', true
        );

end;
$function$;


-- 4. Retrieve the current user's popup preference.

create function public.get_deadline_notification_preference()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;
    v_enabled boolean;

begin

    v_user_id := private.require_active_user();

    select p.deadline_popups_enabled

    into v_enabled

    from public.user_preferences p

    where p.user_id = v_user_id;

    return jsonb_build_object(

        'user_id', v_user_id,

        'deadline_popups_enabled',
            coalesce(v_enabled, true)

    );

end;
$function$;


-- 5. Update the current user's popup preference.

create function public.update_deadline_notification_preference(
    p_enabled boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;

begin

    v_user_id := private.require_active_user();

    if p_enabled is null then

        raise exception
            using
                errcode = '22023',
                message = 'Popup preference is required';

    end if;


    insert into public.user_preferences (

        user_id,
        deadline_popups_enabled

    )

    values (

        v_user_id,
        p_enabled

    )

    on conflict (user_id)

    do update set

        deadline_popups_enabled =
            excluded.deadline_popups_enabled

    where public.user_preferences.deadline_popups_enabled
        is distinct from excluded.deadline_popups_enabled;


    return
        public.get_deadline_notification_preference();

end;
$function$;


-- 6. Retrieve eligible, undismissed notifications.

create function public.get_deadline_notifications(
    p_limit integer default 20
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;
    v_today date;

    v_enabled boolean;
    v_result jsonb;

begin

    v_user_id := private.require_active_user();

    v_today := private.application_today();


    if p_limit is null
       or p_limit not between 1 and 100

    then

        raise exception
            using
                errcode = '22023',
                message =
                    'Notification limit must be between 1 and 100';

    end if;


    select coalesce(

        (
            select p.deadline_popups_enabled
            from public.user_preferences p
            where p.user_id = v_user_id
        ),

        true

    )

    into v_enabled;


    if not v_enabled then

        return jsonb_build_object(

            'user_id', v_user_id,

            'as_of_date', v_today,

            'popups_enabled', false,

            'total_count', 0,

            'returned_count', 0,

            'has_more', false,

            'notifications', '[]'::jsonb

        );

    end if;


    with eligible as materialized (

        select

            n.*,

            case n.notification_type

                when 'project_overdue' then 1

                when 'project_due_today' then 2

                else 3

            end as severity_order

        from
            private.get_eligible_deadline_notifications()
                n

        where not exists (

            select 1

            from public.notification_dismissals d

            where d.user_id = v_user_id

              and d.project_id = n.project_id

              and d.notification_type =
                    n.notification_type

              and d.notification_date =
                    n.notification_date

        )

    ),

    selected as (

        select *

        from eligible

        order by

            severity_order,

            planned_completion_date,

            project_id

        limit p_limit

    )

    select jsonb_build_object(

        'user_id', v_user_id,

        'as_of_date', v_today,

        'popups_enabled', true,

        'total_count',
            (select count(*) from eligible),

        'returned_count',
            (select count(*) from selected),

        'has_more',
            (select count(*) from eligible) > p_limit,

        'notifications',

            coalesce(

                (

                    select jsonb_agg(

                        jsonb_build_object(

                            'project_id',
                                s.project_id,

                            'project_code',
                                s.project_code,

                            'project_name',
                                s.project_name,

                            'priority',
                                s.priority,

                            'status',
                                s.status,

                            'progress',
                                s.progress,

                            'planned_completion_date',
                                s.planned_completion_date,

                            'days_remaining',
                                s.days_remaining,

                            'notification_type',
                                s.notification_type,

                            'notification_date',
                                s.notification_date,

                            'reminder_days',
                                s.reminder_days

                        )

                        order by

                            s.severity_order,

                            s.planned_completion_date,

                            s.project_id

                    )

                    from selected s

                ),

                '[]'::jsonb

            )

    )

    into v_result;


    return v_result;

end;
$function$;


-- 7. Dismiss an individual notification.

create function public.dismiss_deadline_notification(
    p_project_id uuid,
    p_notification_type public.notification_type,
    p_notification_date date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;
    v_today date;

    v_dismissed_at timestamptz;

    v_inserted integer;

begin

    v_user_id := private.require_active_user();

    v_today := private.application_today();


    -- Users may dismiss notifications only
    -- for accessible projects.

    if not private.can_access_project(p_project_id)
    then

        raise exception
            using
                errcode = '42501',
                message = 'Project access denied';

    end if;


    -- Reject invalid or outdated notification requests.

    if p_notification_type is null

    or p_notification_date is distinct from v_today

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid notification date or type';

    end if;


    -- Repeated dismissal is an idempotent operation.

    select d.dismissed_at

    into v_dismissed_at

    from public.notification_dismissals d

    where d.user_id = v_user_id

      and d.project_id = p_project_id

      and d.notification_type = p_notification_type

      and d.notification_date = p_notification_date;


    if found then

        return jsonb_build_object(

            'project_id', p_project_id,

            'notification_type', p_notification_type,

            'notification_date', p_notification_date,

            'dismissed', true,

            'changed', false,

            'dismissed_at', v_dismissed_at

        );

    end if;


    -- Verify that this notification is currently eligible.

    if not exists (

        select 1

        from
            private.get_eligible_deadline_notifications()
                n

        where n.project_id = p_project_id

          and n.notification_type =
                p_notification_type

          and n.notification_date =
                p_notification_date

    ) then

        raise exception
            using
                errcode = '22023',
                message =
                    'Notification is no longer eligible';

    end if;


    insert into public.notification_dismissals (

        user_id,
        project_id,
        notification_type,
        notification_date

    )

    values (

        v_user_id,
        p_project_id,
        p_notification_type,
        p_notification_date

    )

    on conflict (

        user_id,
        project_id,
        notification_type,
        notification_date

    )

    do nothing;


    get diagnostics v_inserted = row_count;


    select d.dismissed_at

    into strict v_dismissed_at

    from public.notification_dismissals d

    where d.user_id = v_user_id

      and d.project_id = p_project_id

      and d.notification_type = p_notification_type

      and d.notification_date = p_notification_date;


    return jsonb_build_object(

        'project_id', p_project_id,

        'notification_type', p_notification_type,

        'notification_date', p_notification_date,

        'dismissed', true,

        'changed', v_inserted = 1,

        'dismissed_at', v_dismissed_at

    );

end;
$function$;


-- 8. Restrict function execution until Phase 04G.

revoke all on function
    private.get_eligible_deadline_notifications()
from public, anon, authenticated;

revoke all on function
    public.get_project_reminder_settings(uuid)
from public, anon, authenticated;

revoke all on function
    public.update_project_reminder_settings(
        uuid,
        boolean,
        integer,
        boolean,
        boolean,
        boolean,
        timestamptz,
        text
    )
from public, anon, authenticated;

revoke all on function
    public.get_deadline_notification_preference()
from public, anon, authenticated;

revoke all on function
    public.update_deadline_notification_preference(boolean)
from public, anon, authenticated;

revoke all on function
    public.get_deadline_notifications(integer)
from public, anon, authenticated;

revoke all on function
    public.dismiss_deadline_notification(
        uuid,
        public.notification_type,
        date
    )
from public, anon, authenticated;
