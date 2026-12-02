
-- Protect original project planned dates.

create function private.protect_project_planned_dates()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if new.planned_start_date
        is distinct from old.planned_start_date
    then
        raise exception
            'Project planned start date is permanently locked'
            using errcode = '23514';
    end if;

    if new.planned_completion_date
        is distinct from old.planned_completion_date
    then
        raise exception
            'Project planned completion date is permanently locked'
            using errcode = '23514';
    end if;

    return new;
end;
$$;

create trigger trg_10_project_planned_dates
before update on public.projects
for each row
execute function
    private.protect_project_planned_dates();

-- Protect original activity planned dates.

create function private.protect_activity_planned_dates()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if new.planned_completion_date
        is distinct from old.planned_completion_date
    then
        raise exception
            'Activity planned completion date is permanently locked'
            using errcode = '23514';
    end if;

    return new;
end;
$$;

create trigger trg_10_activity_planned_dates
before update on public.activities
for each row
execute function
    private.protect_activity_planned_dates();

-- Validate baseline records against source records.

create function private.validate_baseline_insert()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
    v_expected_date date;
begin
    if new.activity_id is null then

        select
            case new.date_type
                when 'planned_start'
                    then p.planned_start_date
                when 'planned_completion'
                    then p.planned_completion_date
            end
        into v_expected_date
        from public.projects p
        where p.id = new.project_id;

    else

        select a.planned_completion_date
        into v_expected_date
        from public.activities a
        where a.id = new.activity_id
          and a.project_id = new.project_id;

    end if;

    if v_expected_date is null
       or new.planned_date
          is distinct from v_expected_date
    then
        raise exception
            'Baseline must match the original planned date'
            using errcode = '23514';
    end if;

    new.locked_at := clock_timestamp();

    return new;
end;
$$;

create trigger trg_10_validate_baseline
before insert on public.planned_baselines
for each row
execute function
    private.validate_baseline_insert();

-- Automatically create project baselines.

create function private.create_project_baselines()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    insert into public.planned_baselines (
        project_id,
        date_type,
        planned_date,
        locked_by
    )
    values
    (
        new.id,
        'planned_start',
        new.planned_start_date,
        new.created_by
    ),
    (
        new.id,
        'planned_completion',
        new.planned_completion_date,
        new.created_by
    );

    return new;
end;
$$;

create trigger trg_20_create_project_baselines
after insert on public.projects
for each row
execute function
    private.create_project_baselines();

-- Automatically create activity baselines.

create function private.create_activity_baseline()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    insert into public.planned_baselines (
        project_id,
        activity_id,
        date_type,
        planned_date,
        locked_by
    )
    values (
        new.project_id,
        new.id,
        'planned_completion',
        new.planned_completion_date,
        new.created_by
    );

    return new;
end;
$$;

create trigger trg_20_create_activity_baseline
after insert on public.activities
for each row
execute function
    private.create_activity_baseline();

-- Prevent baseline modification or removal.

create function private.protect_baseline_records()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    raise exception
        'Original planned baseline records are immutable'
        using errcode = '42501';

    return null;
end;
$$;

create trigger trg_10_protect_baselines
before update or delete
on public.planned_baselines
for each row
execute function
    private.protect_baseline_records();

create trigger trg_10_protect_baseline_truncate
before truncate on public.planned_baselines
for each statement
execute function
    private.protect_baseline_records();

revoke all on all functions in schema private
    from public, anon, authenticated;
