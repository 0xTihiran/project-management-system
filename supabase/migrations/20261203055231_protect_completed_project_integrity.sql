
-- ============================================================
-- Completed project integrity protection
-- Preserve reporting consistency after project completion.
-- ============================================================


-- 1. Central completed project integrity validator.

create function private.validate_completed_project_integrity(
    p_project_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare

    v_project public.projects;
    v_closure public.project_closure_details;

    v_eligible_count bigint;
    v_incomplete_count bigint;
    v_latest_actual_date date;

begin

    if p_project_id is null then
        return;
    end if;


    select p.*
    into v_project
    from public.projects p
    where p.id = p_project_id;


    -- Deleted and noncompleted projects do not
    -- require completed-project integrity validation.

    if not found then
        return;
    end if;

    if v_project.is_deleted
       or v_project.status <> 'completed'
    then
        return;
    end if;


    -- Actual project completion date is mandatory.

    if v_project.actual_completion_date is null then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require an actual completion date';

    end if;


    perform private.validate_actual_dates(

        v_project.actual_start_date,

        v_project.actual_completion_date

    );


    -- Verify closure record.

    select c.*
    into v_closure
    from public.project_closure_details c
    where c.project_id = p_project_id;


    if not found then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require a closure record';

    end if;


    if nullif(
        btrim(v_closure.executive_summary),
        ''
    ) is null then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require an executive summary';

    end if;


    -- Validate all eligible activities.

    select

        count(*),

        count(*) filter (

            where a.status <> 'completed'

               or a.actual_completion_date is null

               or a.progress <> 100

               or a.actual_completion_date >
                    private.application_today()

        ),

        max(a.actual_completion_date)

    into

        v_eligible_count,

        v_incomplete_count,

        v_latest_actual_date

    from private.get_eligible_activities(
        p_project_id
    ) e

    join public.activities a
        on a.id = e.id;


    if v_eligible_count = 0 then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require eligible activities';

    end if;


    if v_incomplete_count > 0 then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects cannot contain incomplete eligible activities';

    end if;


    -- Project completion cannot precede
    -- the latest eligible activity completion.

    if v_latest_actual_date is not null

       and v_project.actual_completion_date
           < v_latest_actual_date

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Project completion cannot precede eligible activity completion';

    end if;


    -- Required custom fields must remain valid.

    perform private.enforce_project_required_custom_fields(
        p_project_id
    );

end;
$function$;


-- 2. Prevent reopening completed projects.

create function private.protect_completed_project_status()
returns trigger
language plpgsql
set search_path = ''
as $function$

begin

    if old.status = 'completed'

       and new.status <> 'completed'

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects cannot be reopened';

    end if;

    return new;

end;
$function$;


create trigger trg_protect_completed_project_status

before update of status

on public.projects

for each row

execute function
    private.protect_completed_project_status();


-- 3. Protect completed project activity structure.
--
-- Information and valid actual-date corrections
-- remain permitted.

create function private.protect_completed_activity_structure()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare

    v_project_id uuid;
    v_project public.projects;

begin

    if tg_op = 'DELETE' then

        v_project_id := old.project_id;

    else

        v_project_id := new.project_id;

    end if;


    select p.*
    into v_project
    from public.projects p
    where p.id = v_project_id;


    if not found
       or v_project.is_deleted
       or v_project.status <> 'completed'
    then

        if tg_op = 'DELETE' then
            return old;
        end if;

        return new;

    end if;


    -- No new activities after completion.

    if tg_op = 'INSERT' then

        raise exception
            using
                errcode = '23514',
                message =
                    'Activities cannot be added to completed projects';

    end if;


    if tg_op = 'DELETE' then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed project activities cannot be physically deleted';

    end if;


    -- Protect hierarchy and activity execution state.

    if new.parent_id
        is distinct from old.parent_id

    or new.sort_order
        is distinct from old.sort_order

    or new.status
        is distinct from old.status

    or new.progress
        is distinct from old.progress

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed project activity structure and execution state are locked';

    end if;


    -- Soft deletion is checked at transaction end.
    -- This preserves the existing cascading project
    -- deletion workflow, which deletes the project last.

    return new;

end;
$function$;


create trigger trg_protect_completed_activity_structure

before insert or update or delete

on public.activities

for each row

execute function
    private.protect_completed_activity_structure();


-- 4. Protect original closure identity and history.

create function private.protect_project_closure_history()
returns trigger
language plpgsql
set search_path = ''
as $function$

begin

    if tg_op in ('DELETE', 'TRUNCATE') then

        raise exception
            using
                errcode = '42501',
                message =
                    'Project closure history cannot be deleted';

    end if;


    if new.project_id
        is distinct from old.project_id

    or new.closed_by
        is distinct from old.closed_by

    or new.closed_at
        is distinct from old.closed_at

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Original project closure identity is immutable';

    end if;

    return new;

end;
$function$;


create trigger trg_protect_project_closure_history

before update or delete

on public.project_closure_details

for each row

execute function
    private.protect_project_closure_history();


create trigger trg_protect_project_closure_truncate

before truncate

on public.project_closure_details

for each statement

execute function
    private.protect_project_closure_history();


-- 5. Deferred integrity trigger.
--
-- Validate the final transaction state rather
-- than an intermediate state during completion
-- or cascading project deletion.

create function private.check_completed_project_integrity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare

    v_project_id uuid;

begin

    if tg_table_name = 'projects' then

        if tg_op = 'DELETE' then

            v_project_id := old.id;

        else

            v_project_id := new.id;

        end if;

    else

        if tg_op = 'DELETE' then

            v_project_id := old.project_id;

        else

            v_project_id := new.project_id;

        end if;

    end if;


    -- Completed project activities cannot be
    -- individually soft-deleted.
    --
    -- Full project deletion remains permitted.

    if tg_table_name = 'activities'
       and tg_op = 'UPDATE'
    then

        if new.is_deleted
           and not old.is_deleted
        then

            if exists (

                select 1
                from public.projects p

                where p.id = v_project_id

                  and p.status = 'completed'

                  and p.is_deleted = false

            ) then

                raise exception
                    using
                        errcode = '23514',
                        message =
                            'Individual activities cannot be deleted from completed projects';

            end if;

        end if;

    end if;


    perform private.validate_completed_project_integrity(
        v_project_id
    );

    return null;

end;
$function$;


-- 6. Install deferred constraint triggers.

create constraint trigger
    trg_completed_integrity_project

after insert or update

on public.projects

deferrable initially deferred

for each row

execute function
    private.check_completed_project_integrity();


create constraint trigger
    trg_completed_integrity_activity

after insert or update or delete

on public.activities

deferrable initially deferred

for each row

execute function
    private.check_completed_project_integrity();


create constraint trigger
    trg_completed_integrity_closure

after insert or update or delete

on public.project_closure_details

deferrable initially deferred

for each row

execute function
    private.check_completed_project_integrity();


-- 7. Restrict helper execution.

revoke all on function
    private.validate_completed_project_integrity(uuid)
from public, anon, authenticated;

revoke all on function
    private.protect_completed_project_status()
from public, anon, authenticated;

revoke all on function
    private.protect_completed_activity_structure()
from public, anon, authenticated;

revoke all on function
    private.protect_project_closure_history()
from public, anon, authenticated;

revoke all on function
    private.check_completed_project_integrity()
from public, anon, authenticated;


-- 8. Validate existing completed projects.

do $verification$
declare

    v_project_id uuid;

begin

    for v_project_id in

        select p.id

        from public.projects p

        where p.status = 'completed'

          and p.is_deleted = false

    loop

        perform
            private.validate_completed_project_integrity(
                v_project_id
            );

    end loop;

    raise notice
        'Existing completed project integrity verified';

end;
$verification$;
