
-- Block destructive operations on protected tables.

create function private.prevent_destructive_operation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    raise exception
        'Operation % is prohibited on protected table %',
        tg_op,
        tg_table_name
        using errcode = '42501';

    return null;
end;
$$;

do $$
declare
    v_table text;
begin
    foreach v_table in array array[
        'projects',
        'activities',
        'attachments',
        'project_members',
        'activity_dependencies'
    ]
    loop

        execute format(
            'create trigger trg_10_prevent_hard_delete
             before delete on public.%I
             for each row
             execute function
                 private.prevent_destructive_operation()',
            v_table
        );

        execute format(
            'create trigger trg_10_prevent_truncate
             before truncate on public.%I
             for each statement
             execute function
                 private.prevent_destructive_operation()',
            v_table
        );

    end loop;
end;
$$;

-- Audit records are append-only.

create trigger trg_10_protect_audit_records
before update or delete on public.audit_logs
for each row
execute function
    private.prevent_destructive_operation();

create trigger trg_10_protect_audit_truncate
before truncate on public.audit_logs
for each statement
execute function
    private.prevent_destructive_operation();

-- Protect project identity and creation metadata.

create function private.protect_project_identity()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if new.id is distinct from old.id
       or new.created_by
          is distinct from old.created_by
    then
        raise exception
            'Project identity and creator cannot change'
            using errcode = '23514';
    end if;

    return new;
end;
$$;

create trigger trg_05_protect_project_identity
before update on public.projects
for each row
execute function
    private.protect_project_identity();

-- Protect activity creation metadata.

create function private.protect_activity_creator()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if new.created_by
       is distinct from old.created_by
    then
        raise exception
            'Activity creator cannot change'
            using errcode = '23514';
    end if;

    return new;
end;
$$;

create trigger trg_05_protect_activity_creator
before update on public.activities
for each row
execute function
    private.protect_activity_creator();

-- Protect deleted records from restoration
-- or subsequent modification.

create function private.protect_deleted_record()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if old.is_deleted = true then
        raise exception
            'Deleted records cannot be modified or restored'
            using errcode = '42501';
    end if;

    if new.is_deleted = true then
        new.deleted_at := clock_timestamp();
    end if;

    return new;
end;
$$;

do $$
declare
    v_table text;
begin
    foreach v_table in array array[
        'projects',
        'activities',
        'attachments'
    ]
    loop
        execute format(
            'create trigger trg_05_protect_deleted_record
             before update on public.%I
             for each row
             execute function
                 private.protect_deleted_record()',
            v_table
        );
    end loop;
end;
$$;

revoke all on all functions in schema private
    from public, anon, authenticated;
