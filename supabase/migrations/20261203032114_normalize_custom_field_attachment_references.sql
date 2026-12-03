
-- ============================================================
-- MIGRATION 47
-- Normalize custom field attachment references
-- ============================================================


-- ============================================================
-- 1. Shared custom field normalization helper
-- ============================================================

create function private.normalize_custom_field_value(
    p_field_type public.custom_field_type,
    p_value jsonb
)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $function$
begin

    -- Preserve all non-file values without modification.

    if p_field_type is distinct from
        'file'::public.custom_field_type then

        return p_value;

    end if;


    -- File values must be JSONB strings.

    if p_value is null

       or jsonb_typeof(p_value)
            is distinct from 'string' then

        raise exception
            'File custom field value must be an attachment UUID'
            using errcode = '22023';

    end if;


    -- Convert every valid PostgreSQL UUID representation
    -- to the canonical lowercase, hyphenated form.

    begin

        return to_jsonb(
            (p_value #>> '{}')::uuid::text
        );

    exception

        when invalid_text_representation then

            raise exception
                'Invalid attachment UUID'
                using errcode = '22023';

    end;

end;
$function$;


-- ============================================================
-- 2. Normalize file values at the database write boundary
-- ============================================================

create function private.normalize_custom_field_value_record()
returns trigger
language plpgsql
set search_path = ''
as $function$
declare

    v_field_type public.custom_field_type;

begin

    select d.field_type

    into strict v_field_type

    from public.custom_field_definitions d

    where d.id = new.field_definition_id

      and d.project_id = new.project_id;


    new.field_value :=
        private.normalize_custom_field_value(
            v_field_type,
            new.field_value
        );


    return new;

end;
$function$;


-- PostgreSQL executes triggers of the same kind
-- in alphabetical order.

create trigger aa_normalize_custom_field_value

before insert or update

on public.custom_field_values

for each row

execute function
    private.normalize_custom_field_value_record();


-- ============================================================
-- 3. Inspect existing file references
-- ============================================================
--
-- Do not silently rewrite historical values.
-- Stop the migration if noncanonical values already exist.
-- ============================================================

do $migration$
declare

    v_noncanonical_count bigint;

begin

    select count(*)

    into v_noncanonical_count

    from public.custom_field_values v

    join public.custom_field_definitions d

      on d.id = v.field_definition_id

     and d.project_id = v.project_id

    where d.field_type = 'file'

      and v.field_value is distinct from

          private.normalize_custom_field_value(
              d.field_type,
              v.field_value
          );


    if v_noncanonical_count > 0 then

        raise exception

            'Found % existing noncanonical file values. Audited data correction is required before applying this migration.',

            v_noncanonical_count;

    end if;

end;
$migration$;


-- ============================================================
-- 4. Normalize mutation input before validation,
--    comparison and persistence
-- ============================================================

do $migration$
declare

    v_definition text;

    v_original text;

    v_marker text :=
        '-- Validate mutation eligibility and typed value.';

begin

    select pg_get_functiondef(

        'public.upsert_custom_field_value(uuid,uuid,uuid,jsonb,text,text)'
        ::regprocedure

    )

    into v_definition;


    v_original := v_definition;


    if strpos(v_definition, v_marker) = 0 then

        raise exception
            'Mutation normalization insertion point not found';

    end if;


    if (
        length(v_definition)

        - length(
            replace(
                v_definition,
                v_marker,
                ''
            )
        )
    ) / length(v_marker) <> 1 then

        raise exception
            'Mutation normalization insertion point is ambiguous';

    end if;


    v_definition := replace(

        v_definition,

        v_marker,

        $replacement$

    -- Normalize file values before validation,
    -- equality comparison and persistence.

    p_value :=
        private.normalize_custom_field_value(

            (
                private.require_custom_field_definition(
                    p_project_id,
                    p_definition_id,
                    true
                )
            ).field_type,

            p_value

        );


    -- Validate mutation eligibility and typed value.

$replacement$

    );


    if v_definition is not distinct from v_original then

        raise exception
            'Mutation function was not modified';

    end if;


    execute v_definition;

end;
$migration$;


-- ============================================================
-- 5. Use UUID equality in the value snapshot
-- ============================================================

do $migration$
declare

    v_definition text;

    v_original text;

    v_pattern text :=
        'a\.id::text[[:space:]]*=[[:space:]]*v_value[[:space:]]*->>[[:space:]]*''field_value''';

begin

    select pg_get_functiondef(

        'private.get_custom_field_value_snapshot(uuid,uuid,uuid)'
        ::regprocedure

    )

    into v_definition;


    v_original := v_definition;


    v_definition := regexp_replace(

        v_definition,

        v_pattern,

        'a.id = (v_value ->> ''field_value'')::uuid'

    );


    if v_definition is not distinct from v_original then

        raise exception
            'Value snapshot UUID comparison was not modified';

    end if;


    execute v_definition;

end;
$migration$;


-- ============================================================
-- 6. Use UUID equality in the definition snapshot
-- ============================================================

do $migration$
declare

    v_definition text;

    v_original text;

    v_pattern text :=
        'v\.field_value[[:space:]]*#>>[[:space:]]*''\{\}''[[:space:]]*=[[:space:]]*a\.id::text';

begin

    select pg_get_functiondef(

        'private.get_custom_field_definition_snapshot(uuid,uuid)'
        ::regprocedure

    )

    into v_definition;


    v_original := v_definition;


    v_definition := regexp_replace(

        v_definition,

        v_pattern,

        $replacement$

        case

            when v_definition.field_type = 'file'

            then (v.field_value #>> '{}')::uuid

            else null::uuid

        end = a.id

$replacement$

    );


    if v_definition is not distinct from v_original then

        raise exception
            'Definition snapshot UUID comparison was not modified';

    end if;


    execute v_definition;

end;
$migration$;


-- ============================================================
-- 7. Preserve restricted execution permissions
-- ============================================================

revoke all on function

    private.normalize_custom_field_value(
        public.custom_field_type,
        jsonb
    )

from public, anon, authenticated;


revoke all on function

    private.normalize_custom_field_value_record()

from public, anon, authenticated;


revoke all on function

    private.get_custom_field_value_snapshot(
        uuid,
        uuid,
        uuid
    )

from public, anon, authenticated;


revoke all on function

    private.get_custom_field_definition_snapshot(
        uuid,
        uuid
    )

from public, anon, authenticated;


revoke all on function

    public.upsert_custom_field_value(
        uuid,
        uuid,
        uuid,
        jsonb,
        text,
        text
    )

from public, anon, authenticated;


-- ============================================================
-- 8. Verify migration installation
-- ============================================================

do $verification$
declare

    v_function_definition text;

begin

    if to_regprocedure(

        'private.normalize_custom_field_value(public.custom_field_type,jsonb)'

    ) is null then

        raise exception
            'Normalization helper was not installed';

    end if;


    if to_regprocedure(

        'private.normalize_custom_field_value_record()'

    ) is null then

        raise exception
            'Normalization trigger function was not installed';

    end if;


    if not exists (

        select 1

        from pg_trigger t

        where t.tgrelid =
            'public.custom_field_values'::regclass

          and t.tgname =
            'aa_normalize_custom_field_value'

          and not t.tgisinternal

          and t.tgenabled in ('O', 'A')

    ) then

        raise exception
            'Normalization trigger was not installed';

    end if;


    select pg_get_functiondef(

        'public.upsert_custom_field_value(uuid,uuid,uuid,jsonb,text,text)'
        ::regprocedure

    )

    into v_function_definition;


    if strpos(

        v_function_definition,

        'private.normalize_custom_field_value('

    ) = 0 then

        raise exception
            'Mutation normalization was not installed';

    end if;


    if private.normalize_custom_field_value(

        'file',

        '"A0EEBC99-9C0B-4EF8-BB6D-6BB9BD380A11"'::jsonb

    ) is distinct from

        '"a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11"'::jsonb

    then

        raise exception
            'Canonical UUID normalization failed';

    end if;


    if has_function_privilege(

        'authenticated',

        'public.upsert_custom_field_value(uuid,uuid,uuid,jsonb,text,text)',

        'EXECUTE'

    ) then

        raise exception
            'Unexpected authenticated mutation permission';

    end if;


    if has_function_privilege(

        'anon',

        'public.upsert_custom_field_value(uuid,uuid,uuid,jsonb,text,text)',

        'EXECUTE'

    ) then

        raise exception
            'Unexpected anonymous mutation permission';

    end if;


    raise notice
        'Migration 47 installation verified successfully';

end;
$verification$;


-- ============================================================
-- 9. Documentation
-- ============================================================

comment on function

    private.normalize_custom_field_value(
        public.custom_field_type,
        jsonb
    )

is

    'Normalizes file custom field attachment UUIDs to canonical JSONB strings while preserving all other field types.';


comment on function

    private.normalize_custom_field_value_record()

is

    'Enforces canonical attachment UUID storage across custom field value insertion and update paths.';


comment on trigger

    aa_normalize_custom_field_value

on public.custom_field_values

is

    'Normalizes file custom field values before subsequent database validation and persistence.';
