BEGIN;
-- ============================================================
-- Persistent custom field mutation revision protection
-- ============================================================

-- Prevent concurrent value writes during installation
-- and initialization of revision records.

lock table public.custom_field_values
    in share row exclusive mode;


-- ============================================================
-- 1. Persistent target-level revisions
-- ============================================================

create table private.custom_field_value_revisions (

    project_id uuid not null,

    activity_id uuid,

    field_definition_id uuid not null,

    revision bigint not null default 0,

    updated_at timestamptz not null
        default clock_timestamp(),

    constraint cf_value_revision_nonnegative
        check (revision >= 0),

    constraint cf_value_revision_project_fk
        foreign key (project_id)
        references public.projects(id)
        on delete restrict,

    constraint cf_value_revision_activity_fk
        foreign key (activity_id)
        references public.activities(id)
        on delete restrict,

    constraint cf_value_revision_definition_fk
        foreign key (field_definition_id)
        references public.custom_field_definitions(id)
        on delete restrict,

    constraint cf_value_revision_unique_target
        unique nulls not distinct (
            project_id,
            activity_id,
            field_definition_id
        )

);

comment on table private.custom_field_value_revisions
is 'Persistent target revisions surviving custom field value removal.';


-- ============================================================
-- 2. Persistent definition-level revisions
-- ============================================================

create table private.custom_field_definition_revisions (

    project_id uuid not null,

    field_definition_id uuid not null,

    revision bigint not null default 0,

    updated_at timestamptz not null
        default clock_timestamp(),

    constraint cf_definition_revision_pk
        primary key (
            project_id,
            field_definition_id
        ),

    constraint cf_definition_revision_nonnegative
        check (revision >= 0),

    constraint cf_definition_revision_project_fk
        foreign key (project_id)
        references public.projects(id)
        on delete restrict,

    constraint cf_definition_revision_definition_fk
        foreign key (field_definition_id)
        references public.custom_field_definitions(id)
        on delete restrict

);

comment on table private.custom_field_definition_revisions
is 'Aggregate mutation revisions for custom field definitions.';


-- ============================================================
-- 3. Restrict direct access
-- ============================================================

alter table private.custom_field_value_revisions
    enable row level security;

alter table private.custom_field_definition_revisions
    enable row level security;

revoke all on table
    private.custom_field_value_revisions
from public, anon, authenticated;

revoke all on table
    private.custom_field_definition_revisions
from public, anon, authenticated;


-- ============================================================
-- 4. Initialize existing saved values
-- ============================================================

insert into private.custom_field_value_revisions (
    project_id,
    activity_id,
    field_definition_id,
    revision
)
select
    v.project_id,
    v.activity_id,
    v.field_definition_id,
    1
from public.custom_field_values v;


insert into private.custom_field_definition_revisions (
    project_id,
    field_definition_id,
    revision
)
select
    v.project_id,
    v.field_definition_id,
    count(*)::bigint
from public.custom_field_values v
group by
    v.project_id,
    v.field_definition_id;


-- ============================================================
-- 5. Retrieve target-level revision
-- ============================================================

create or replace function
private.get_custom_field_value_revision(
    p_project_id uuid,
    p_activity_id uuid,
    p_definition_id uuid
)
returns bigint
language sql
stable
set search_path = ''
as $function$

    select coalesce(

        (
            select r.revision

            from private.custom_field_value_revisions r

            where r.project_id = p_project_id

              and r.activity_id
                  is not distinct from p_activity_id

              and r.field_definition_id =
                  p_definition_id
        ),

        0::bigint

    );

$function$;


-- ============================================================
-- 6. Retrieve definition-level revision
-- ============================================================

create or replace function
private.get_custom_field_definition_revision(
    p_project_id uuid,
    p_definition_id uuid
)
returns bigint
language sql
stable
set search_path = ''
as $function$

    select coalesce(

        (
            select r.revision

            from private.custom_field_definition_revisions r

            where r.project_id = p_project_id

              and r.field_definition_id =
                  p_definition_id
        ),

        0::bigint

    );

$function$;


-- ============================================================
-- 7. Automatic mutation revision trigger
-- ============================================================

create or replace function
private.record_custom_field_mutation_revision()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
    v_project_id uuid;
    v_activity_id uuid;
    v_definition_id uuid;
begin

    -- Ignore updates that do not change the saved value.

    if tg_op = 'UPDATE' then

        if new.field_value
            is not distinct from old.field_value
        then
            return new;
        end if;

    end if;


    -- DELETE must use OLD because the saved row
    -- will no longer exist.

    if tg_op = 'DELETE' then

        v_project_id := old.project_id;
        v_activity_id := old.activity_id;
        v_definition_id := old.field_definition_id;

    else

        v_project_id := new.project_id;
        v_activity_id := new.activity_id;
        v_definition_id := new.field_definition_id;

    end if;


    -- Increment the specific target revision.

    insert into private.custom_field_value_revisions
        as r (
            project_id,
            activity_id,
            field_definition_id,
            revision,
            updated_at
        )
    values (
        v_project_id,
        v_activity_id,
        v_definition_id,
        1,
        clock_timestamp()
    )

    on conflict on constraint
        cf_value_revision_unique_target

    do update set

        revision = r.revision + 1,

        updated_at = clock_timestamp();


    -- Increment the aggregate definition revision.

    insert into private.custom_field_definition_revisions
        as r (
            project_id,
            field_definition_id,
            revision,
            updated_at
        )
    values (
        v_project_id,
        v_definition_id,
        1,
        clock_timestamp()
    )

    on conflict on constraint
        cf_definition_revision_pk

    do update set

        revision = r.revision + 1,

        updated_at = clock_timestamp();


    if tg_op = 'DELETE' then
        return old;
    end if;

    return new;

end;
$function$;


create trigger trg_20_custom_field_mutation_revision

after insert or update or delete

on public.custom_field_values

for each row

execute function
    private.record_custom_field_mutation_revision();


-- ============================================================
-- 8. Protect persistent revision records
-- ============================================================

create or replace function
private.protect_custom_field_revision_history()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin

    if tg_op in ('DELETE', 'TRUNCATE') then

        raise exception
            'Custom field revision history cannot be removed'
            using errcode = '42501';

    end if;

    if tg_op = 'UPDATE' then

        if new.revision <> old.revision + 1 then

            raise exception
                'Custom field revisions must increase by one'
                using errcode = '23514';

        end if;

        if new.project_id
            is distinct from old.project_id

        or new.field_definition_id
            is distinct from old.field_definition_id

        then

            raise exception
                'Custom field revision identity cannot change'
                using errcode = '23514';

        end if;

        -- The target-level table also contains activity_id.

        if tg_table_name =
            'custom_field_value_revisions'
        then

            if (to_jsonb(new) -> 'activity_id')
                is distinct from
               (to_jsonb(old) -> 'activity_id')
            then

                raise exception
                    'Custom field target identity cannot change'
                    using errcode = '23514';

            end if;

        end if;

    end if;

    return new;

end;
$function$;


create trigger trg_protect_cf_value_revisions

before update or delete

on private.custom_field_value_revisions

for each row

execute function
    private.protect_custom_field_revision_history();


create trigger trg_protect_cf_definition_revisions

before update or delete

on private.custom_field_definition_revisions

for each row

execute function
    private.protect_custom_field_revision_history();


create trigger trg_protect_cf_value_revision_truncate

before truncate

on private.custom_field_value_revisions

for each statement

execute function
    private.protect_custom_field_revision_history();


create trigger trg_protect_cf_definition_revision_truncate

before truncate

on private.custom_field_definition_revisions

for each statement

execute function
    private.protect_custom_field_revision_history();


-- ============================================================
-- 9. Extend existing snapshot implementations
--
-- Preserve existing authorization, field metadata,
-- saved values and attachment snapshot behaviour.
-- ============================================================

do $migration$
declare
    v_original_sql text;
    v_updated_sql text;
    v_marker text := 'v_snapshot := jsonb_build_object(';
begin

    -- --------------------------------------------------------
    -- Target-level value snapshot
    -- --------------------------------------------------------

    v_original_sql := pg_get_functiondef(
        'private.get_custom_field_value_snapshot(uuid,uuid,uuid)'
        ::regprocedure
    );

    if strpos(v_original_sql, v_marker) = 0 then

        raise exception
            'Value snapshot insertion marker not found';

    end if;

    v_updated_sql := replace(

        v_original_sql,

        v_marker,

        v_marker || E'\n' ||

        $revision$
        'mutation_revision',
            private.get_custom_field_value_revision(
                p_project_id,
                p_activity_id,
                p_definition_id
            ),
        $revision$

    );

    if v_updated_sql = v_original_sql then

        raise exception
            'Value snapshot revision integration failed';

    end if;

    execute v_updated_sql;


    -- --------------------------------------------------------
    -- Aggregate definition snapshot
    -- --------------------------------------------------------

    v_original_sql := pg_get_functiondef(
        'private.get_custom_field_definition_snapshot(uuid,uuid)'
        ::regprocedure
    );

    if strpos(v_original_sql, v_marker) = 0 then

        raise exception
            'Definition snapshot insertion marker not found';

    end if;

    v_updated_sql := replace(

        v_original_sql,

        v_marker,

        v_marker || E'\n' ||

        $revision$
        'mutation_revision',
            private.get_custom_field_definition_revision(
                p_project_id,
                p_definition_id
            ),
        $revision$

    );

    if v_updated_sql = v_original_sql then

        raise exception
            'Definition snapshot revision integration failed';

    end if;

    execute v_updated_sql;

end;
$migration$;


-- ============================================================
-- 10. Function execution restrictions
-- ============================================================

revoke all on function
    private.get_custom_field_value_revision(
        uuid, uuid, uuid
    )
from public, anon, authenticated;

revoke all on function
    private.get_custom_field_definition_revision(
        uuid, uuid
    )
from public, anon, authenticated;

revoke all on function
    private.record_custom_field_mutation_revision()
from public, anon, authenticated;

revoke all on function
    private.protect_custom_field_revision_history()
from public, anon, authenticated;

revoke all on function
    private.get_custom_field_value_snapshot(
        uuid, uuid, uuid
    )
from public, anon, authenticated;

revoke all on function
    private.get_custom_field_definition_snapshot(
        uuid, uuid
    )
from public, anon, authenticated;


-- ============================================================
-- 11. Installation assertions
-- ============================================================

do $verify$
begin

    if to_regclass(
        'private.custom_field_value_revisions'
    ) is null then

        raise exception
            'Target revision table was not installed';

    end if;

    if to_regclass(
        'private.custom_field_definition_revisions'
    ) is null then

        raise exception
            'Definition revision table was not installed';

    end if;


    if not exists (

        select 1

        from pg_trigger

        where tgrelid =
            'public.custom_field_values'::regclass

          and tgname =
            'trg_20_custom_field_mutation_revision'

          and tgenabled = 'O'

    ) then

        raise exception
            'Mutation revision trigger is not enabled';

    end if;


    if exists (

        select 1

        from public.custom_field_values v

        where private.get_custom_field_value_revision(
            v.project_id,
            v.activity_id,
            v.field_definition_id
        ) < 1

    ) then

        raise exception
            'Existing value revision initialization failed';

    end if;


    if strpos(

        pg_get_functiondef(
            'private.get_custom_field_value_snapshot(uuid,uuid,uuid)'
            ::regprocedure
        ),

        'private.get_custom_field_value_revision('

    ) = 0 then

        raise exception
            'Value snapshot revision integration missing';

    end if;


    if strpos(

        pg_get_functiondef(
            'private.get_custom_field_definition_snapshot(uuid,uuid)'
            ::regprocedure
        ),

        'private.get_custom_field_definition_revision('

    ) = 0 then

        raise exception
            'Definition snapshot revision integration missing';

    end if;


    raise notice
        'Persistent custom field mutation revisions installed';

    raise notice
        'Value and definition snapshot revisions integrated';

end;
$verify$;
COMMIT;