
create function private.require_pm_role()
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid;
begin
    v_user_id := private.require_active_user();

    if not private.is_project_manager() then
        raise exception
            'Project Manager permission required'
            using errcode = '42501';
    end if;

    return v_user_id;
end;
$$;


create function private.application_today()
returns date
language sql
stable
set search_path = ''
as $$
    select (
        current_timestamp
        at time zone 'Asia/Colombo'
    )::date;
$$;


create function private.require_active_project(
    p_project_id uuid
)
returns public.projects
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_project public.projects%rowtype;
begin
    select *
    into v_project
    from public.projects
    where id = p_project_id
      and is_deleted = false;

    if not found then
        raise exception
            'Active project not found'
            using errcode = 'P0002';
    end if;

    return v_project;
end;
$$;



create function private.require_active_activity(
    p_project_id uuid,
    p_activity_id uuid
)
returns public.activities
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_activity public.activities%rowtype;
begin
    select a.*
    into v_activity
    from public.activities a
    join public.projects p
        on p.id = a.project_id
    where a.id = p_activity_id
      and a.project_id = p_project_id
      and a.is_deleted = false
      and p.is_deleted = false;

    if not found then
        raise exception
            'Active activity not found in this project'
            using errcode = 'P0002';
    end if;

    return v_activity;
end;
$$;


create function private.begin_project_mutation(
    p_project_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid;
begin
    -- Initial authorization.

    v_user_id :=
        private.require_project_manager(
            p_project_id
        );

    -- Serialize mutations for this project.

    perform private.lock_project_structure(
        p_project_id
    );

    -- Recheck authorization after acquiring the lock.

    v_user_id :=
        private.require_project_manager(
            p_project_id
        );

    perform private.require_active_project(
        p_project_id
    );

    return v_user_id;
end;
$$;


create function private.require_deletion_reason(
    p_reason text
)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
    v_reason text;
begin
    v_reason := btrim(
        coalesce(p_reason, '')
    );

    if char_length(v_reason) = 0 then
        raise exception
            'A deletion reason is required'
            using errcode = '22023';
    end if;

    if char_length(v_reason) > 2000 then
        raise exception
            'Deletion reason cannot exceed 2000 characters'
            using errcode = '22023';
    end if;

    return v_reason;
end;
$$;


create function private.require_record_name(
    p_name text
)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
    v_name text;
begin
    v_name := btrim(
        coalesce(p_name, '')
    );

    if char_length(v_name) = 0 then
        raise exception
            'Record name is required'
            using errcode = '22023';
    end if;

    if char_length(v_name) > 250 then
        raise exception
            'Record name cannot exceed 250 characters'
            using errcode = '22023';
    end if;

    return v_name;
end;
$$;



create function private.validate_progress(
    p_progress numeric
)
returns numeric
language plpgsql
immutable
set search_path = ''
as $$
begin
    if p_progress is null
       or p_progress < 0
       or p_progress > 100
    then
        raise exception
            'Progress must be between 0 and 100'
            using errcode = '22023';
    end if;

    return round(p_progress, 2);
end;
$$;


create function private.validate_actual_dates(
    p_actual_start_date date,
    p_actual_completion_date date
)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
    v_today date :=
        private.application_today();
begin
    if p_actual_start_date is not null
       and p_actual_start_date > v_today
    then
        raise exception
            'Actual start date cannot be in the future'
            using errcode = '22023';
    end if;

    if p_actual_completion_date is not null
       and p_actual_completion_date > v_today
    then
        raise exception
            'Actual completion date cannot be in the future'
            using errcode = '22023';
    end if;

    if p_actual_start_date is not null
       and p_actual_completion_date is not null
       and p_actual_completion_date <
           p_actual_start_date
    then
        raise exception
            'Actual completion date cannot precede actual start date'
            using errcode = '22023';
    end if;
end;
$$;


create function private.set_audit_reason(
    p_reason text
)
returns void
language plpgsql
set search_path = ''
as $$
declare
    v_reason text;
begin
    v_reason := btrim(
        coalesce(p_reason, '')
    );

    if char_length(v_reason) > 2000 then
        raise exception
            'Audit reason cannot exceed 2000 characters'
            using errcode = '22023';
    end if;

    perform set_config(
        'pms.audit_reason',
        v_reason,
        true
    );
end;
$$;

create function private.get_audit_reason()
returns text
language sql
stable
set search_path = ''
as $$
    select nullif(
        current_setting(
            'pms.audit_reason',
            true
        ),
        ''
    );
$$;


create function private.populate_audit_context()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if new.reason is null then
        new.reason :=
            private.get_audit_reason();
    end if;

    new.performed_at :=
        clock_timestamp();

    new.transaction_id :=
        txid_current();

    return new;
end;
$$;

create trigger trg_05_populate_audit_context
before insert on public.audit_logs
for each row
execute function
    private.populate_audit_context();



revoke all on all functions in schema private
    from public, anon, authenticated;

alter default privileges in schema private
    revoke execute on functions
    from public, anon, authenticated;

