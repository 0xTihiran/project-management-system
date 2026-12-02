
create function private.set_record_timestamps()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if tg_op = 'INSERT' then
        new.created_at := clock_timestamp();
        new.updated_at := new.created_at;
    else
        new.created_at := old.created_at;
        new.updated_at := clock_timestamp();
    end if;

    return new;
end;
$$;

create function private.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    new.updated_at := clock_timestamp();
    return new;
end;
$$;

do $$
declare
    v_table text;
begin
    foreach v_table in array array[
        'profiles',
        'projects',
        'activities',
        'activity_dependencies',
        'project_reminder_settings',
        'custom_field_definitions',
        'custom_field_values',
        'user_preferences'
    ]
    loop
        execute format(
            'create trigger trg_90_record_timestamps
             before insert or update
             on public.%I
             for each row
             execute function
                 private.set_record_timestamps()',
            v_table
        );
    end loop;
end;
$$;

create trigger trg_90_closure_timestamp
before insert or update
on public.project_closure_details
for each row
execute function private.set_updated_at();

revoke all on function
    private.set_record_timestamps()
    from public, anon, authenticated;

revoke all on function
    private.set_updated_at()
    from public, anon, authenticated;
