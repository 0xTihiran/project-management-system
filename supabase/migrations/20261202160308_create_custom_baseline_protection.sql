
create function private.protect_custom_field_value()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
    v_field_type public.custom_field_type;
    v_field_scope public.custom_field_scope;
    v_is_active boolean;
    v_date_text text;
    v_date date;
begin
    if tg_op = 'DELETE' then
        if old.is_locked then
            raise exception
                'Locked planned-date values cannot be deleted'
                using errcode = '42501';
        end if;

        return old;
    end if;

    if tg_op = 'UPDATE' then

        if new.id is distinct from old.id
           or new.project_id
              is distinct from old.project_id
           or new.activity_id
              is distinct from old.activity_id
           or new.field_definition_id
              is distinct from old.field_definition_id
        then
            raise exception
                'Custom field value identity cannot change'
                using errcode = '23514';
        end if;

        if old.is_locked then
            raise exception
                'Saved custom planned date is permanently locked'
                using errcode = '42501';
        end if;

    end if;

    select
        d.field_type,
        d.field_scope,
        d.is_active
    into
        v_field_type,
        v_field_scope,
        v_is_active
    from public.custom_field_definitions d
    where d.id = new.field_definition_id
      and d.project_id = new.project_id
    for update;

    if not found or not v_is_active then
        raise exception
            'Active custom field definition required'
            using errcode = '23514';
    end if;

    if v_field_scope = 'project'
       and new.activity_id is not null
    then
        raise exception
            'Field is restricted to project records'
            using errcode = '23514';
    end if;

    if v_field_scope = 'activity'
       and new.activity_id is null
    then
        raise exception
            'Field is restricted to activity records'
            using errcode = '23514';
    end if;

    if v_field_type = 'planned_date' then

        if jsonb_typeof(new.field_value) <> 'string'
        then
            raise exception
                'Planned date must be a JSON string'
                using errcode = '23514';
        end if;

        v_date_text := new.field_value #>> '{}';

        if v_date_text !~
            '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
        then
            raise exception
                'Planned date must use YYYY-MM-DD format'
                using errcode = '23514';
        end if;

        v_date := v_date_text::date;

        new.is_locked := true;
        new.locked_at := clock_timestamp();
        new.locked_by := new.updated_by;

    else

        new.is_locked := false;
        new.locked_at := null;
        new.locked_by := null;

    end if;

    return new;
end;
$$;

create trigger trg_10_protect_custom_value
before insert or update or delete
on public.custom_field_values
for each row
execute function
    private.protect_custom_field_value();

-- Protect definitions containing saved planned dates.

create function private.protect_custom_field_definition()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
    v_has_locked_values boolean;
begin
    select exists (
        select 1
        from public.custom_field_values v
        where v.field_definition_id = old.id
          and v.is_locked = true
    )
    into v_has_locked_values;

    if tg_op = 'DELETE' then

        if v_has_locked_values then
            raise exception
                'Definition contains immutable planned dates'
                using errcode = '42501';
        end if;

        return old;
    end if;

    if new.id is distinct from old.id
       or new.project_id
          is distinct from old.project_id
    then
        raise exception
            'Custom field definition identity cannot change'
            using errcode = '23514';
    end if;

    if new.field_type is distinct from old.field_type
       and exists (
           select 1
           from public.custom_field_values v
           where v.field_definition_id = old.id
       )
    then
        raise exception
            'Cannot change the type of a field containing values'
            using errcode = '23514';
    end if;

    if v_has_locked_values then

        if new.field_key is distinct from old.field_key
           or new.field_type
              is distinct from old.field_type
           or new.field_scope
              is distinct from old.field_scope
           or new.is_active
              is distinct from old.is_active
        then
            raise exception
                'Cannot change the identity or availability of a locked planned-date field'
                using errcode = '42501';
        end if;

    end if;

    return new;
end;
$$;

create trigger trg_10_protect_custom_definition
before update or delete
on public.custom_field_definitions
for each row
execute function
    private.protect_custom_field_definition();

create trigger trg_10_protect_custom_values_truncate
before truncate on public.custom_field_values
for each statement
execute function
    private.protect_baseline_records();

revoke all on all functions in schema private
    from public, anon, authenticated;
