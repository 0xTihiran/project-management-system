
-- ============================================================
-- System-wide required custom field enforcement
-- Validate the final transaction state.
-- ============================================================


-- 1. Central transaction-level validation helper.

create function private.enforce_project_required_custom_fields(
    p_project_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin

    if p_project_id is null then
        return;
    end if;

    -- Deleted projects retain historical data.
    if not exists (
        select 1
        from public.projects p
        where p.id = p_project_id
          and p.is_deleted = false
    ) then
        return;
    end if;

    -- Avoid unnecessary validation for projects
    -- without active required custom fields.
    if not exists (
        select 1
        from public.custom_field_definitions d
        where d.project_id = p_project_id
          and d.is_active = true
          and d.is_required = true
    ) then
        return;
    end if;

    -- Reuse the existing centralized validator.
    perform private.validate_required_custom_fields(
        p_project_id,
        null::uuid
    );

end;
$function$;


-- 2. Shared deferred constraint trigger function.

create function private.check_required_custom_field_integrity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare

    v_project_id uuid;

begin

    if TG_TABLE_NAME = 'projects' then

        if TG_OP = 'DELETE' then
            v_project_id := old.id;
        else
            v_project_id := new.id;
        end if;

    else

        if TG_OP = 'DELETE' then
            v_project_id := old.project_id;
        else
            v_project_id := new.project_id;
        end if;

    end if;

    perform private.enforce_project_required_custom_fields(
        v_project_id
    );

    -- Return value ignored by AFTER triggers.
    return null;

end;
$function$;


-- 3. Project-level enforcement.

create constraint trigger
    trg_required_fields_project

after insert or update
on public.projects

deferrable initially deferred

for each row

execute function
    private.check_required_custom_field_integrity();


-- 4. Activity and nested sub-part enforcement.

create constraint trigger
    trg_required_fields_activity

after insert or update
on public.activities

deferrable initially deferred

for each row

execute function
    private.check_required_custom_field_integrity();


-- 5. Custom field definition enforcement.

create constraint trigger
    trg_required_fields_definition

after insert or update or delete
on public.custom_field_definitions

deferrable initially deferred

for each row

execute function
    private.check_required_custom_field_integrity();


-- 6. Custom field value enforcement.

create constraint trigger
    trg_required_fields_value

after insert or update or delete
on public.custom_field_values

deferrable initially deferred

for each row

execute function
    private.check_required_custom_field_integrity();


-- 7. Attachment availability enforcement.
--
-- Prevent a required file field from referencing
-- an attachment that has been removed.

create constraint trigger
    trg_required_fields_attachment

after insert or update or delete
on public.attachments

deferrable initially deferred

for each row

execute function
    private.check_required_custom_field_integrity();


-- 8. Restrict private function execution.

revoke all on function
    private.enforce_project_required_custom_fields(uuid)
from public, anon, authenticated;

revoke all on function
    private.check_required_custom_field_integrity()
from public, anon, authenticated;


-- 9. Validate existing project data.
--
-- Do not silently repair or discard existing values.

do $verification$
declare

    v_project_id uuid;

begin

    for v_project_id in

        select distinct p.id

        from public.projects p

        join public.custom_field_definitions d
            on d.project_id = p.id

        where p.is_deleted = false
          and d.is_active = true
          and d.is_required = true

    loop

        perform private.enforce_project_required_custom_fields(
            v_project_id
        );

    end loop;

    raise notice
        'Existing required custom field integrity verified';

end;
$verification$;
