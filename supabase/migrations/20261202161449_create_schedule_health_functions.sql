
create function private.calculate_schedule_health(
    p_status text,
    p_planned_completion_date date,
    p_reminder_days integer default 7,
    p_today date default private.application_today()
)
returns public.schedule_health
language plpgsql
stable
set search_path = ''
as $$
declare
    v_days_remaining integer;
begin
    if p_status = 'completed' then
        return 'completed';
    end if;

    if p_status = 'cancelled' then
        return 'cancelled';
    end if;

    if p_planned_completion_date is null
       or p_today is null
    then
        raise exception
            'Schedule calculation requires valid dates'
            using errcode = '22023';
    end if;

    if p_reminder_days is null
       or p_reminder_days < 1
       or p_reminder_days > 365
    then
        raise exception
            'Reminder period must be between 1 and 365 days'
            using errcode = '22023';
    end if;

    v_days_remaining :=
        p_planned_completion_date - p_today;

    if v_days_remaining < 0 then
        return 'overdue';

    elsif v_days_remaining = 0 then
        return 'due_today';

    elsif v_days_remaining <= p_reminder_days then
        return 'due_soon';

    else
        return 'on_track';

    end if;
end;
$$;


create function private.get_project_schedule_health(
    p_project_id uuid
)
returns public.schedule_health
language sql
stable
security definer
set search_path = ''
as $$
    select private.calculate_schedule_health(
        p.status::text,
        p.planned_completion_date,
        coalesce(r.reminder_days, 7),
        private.application_today()
    )
    from public.projects p
    left join public.project_reminder_settings r
        on r.project_id = p.id
    where p.id = p_project_id
      and p.is_deleted = false;
$$;


create function private.get_activity_schedule_health(
    p_project_id uuid,
    p_activity_id uuid
)
returns public.schedule_health
language sql
stable
security definer
set search_path = ''
as $$
    select private.calculate_schedule_health(
        a.status::text,
        a.planned_completion_date,
        coalesce(r.reminder_days, 7),
        private.application_today()
    )
    from public.activities a
    join public.projects p
        on p.id = a.project_id
    left join public.project_reminder_settings r
        on r.project_id = a.project_id
    where a.id = p_activity_id
      and a.project_id = p_project_id
      and a.is_deleted = false
      and p.is_deleted = false;
$$;


create function private.calculate_days_remaining(
    p_planned_completion_date date
)
returns integer
language sql
stable
set search_path = ''
as $$
    select
        p_planned_completion_date
        - private.application_today();
$$;

revoke all on all functions in schema private
    from public, anon, authenticated;


