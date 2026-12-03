
-- ============================================================
-- Persistent completed project report snapshots
-- Immutable report storage and content integrity protection.
-- ============================================================


-- 1. Report reference sequence.
--
-- Global sequence prevents concurrent reference collisions.
-- Sequence gaps are permitted following transaction rollback.

create sequence private.project_report_reference_seq
    as bigint
    start with 1
    increment by 1
    minvalue 1
    maxvalue 999999999999
    no cycle;


revoke all on sequence
    private.project_report_reference_seq
from public, anon, authenticated;


-- 2. Persistent report storage.

create table public.project_reports (

    id uuid primary key
        default gen_random_uuid(),

    project_id uuid not null,

    report_reference text not null,

    report_type text not null
        default 'completed_project',

    project_code text not null,

    project_name text not null,

    report_title text not null,

    report_data jsonb not null,

    content_hash text not null,

    content_size_bytes bigint not null,

    data_schema_version integer not null
        default 1,

    generated_by uuid not null,

    generated_by_name text not null,

    generated_by_role public.user_role not null,

    generated_at timestamptz not null
        default clock_timestamp(),

    generation_reason text,


    constraint project_reports_project_fk

        foreign key (project_id)

        references public.projects(id)

        on delete restrict,


    constraint project_reports_generator_fk

        foreign key (generated_by)

        references public.profiles(id)

        on delete restrict,


    constraint project_reports_reference_unique

        unique (report_reference),


    constraint project_reports_reference_format

        check (

            report_reference ~
                '^RPT-[0-9]{8}-[0-9]{12}$'

        ),


    constraint project_reports_type_valid

        check (
            report_type = 'completed_project'
        ),


    constraint project_reports_code_present

        check (
            length(btrim(project_code)) > 0
        ),


    constraint project_reports_name_present

        check (
            length(btrim(project_name)) > 0
        ),


    constraint project_reports_title_present

        check (
            length(btrim(report_title)) > 0
        ),


    constraint project_reports_data_object

        check (
            jsonb_typeof(report_data) = 'object'
        ),


    constraint project_reports_hash_format

        check (
            content_hash ~ '^[0-9a-f]{64}$'
        ),


    constraint project_reports_content_size_valid

        check (
            content_size_bytes > 0
        ),


    constraint project_reports_schema_valid

        check (
            data_schema_version > 0
        ),


    constraint project_reports_generator_name_present

        check (
            length(btrim(generated_by_name)) > 0
        ),


    constraint project_reports_generator_role_valid

        check (
            generated_by_role = 'project_manager'
        ),


    constraint project_reports_reason_valid

        check (

            generation_reason is null

            or (

                length(btrim(generation_reason)) > 0

                and length(generation_reason) <= 2000

            )

        )

);


-- 3. Enable security immediately.
--
-- Public API grants and RLS policies are deferred
-- to the dedicated authorization implementation.

alter table public.project_reports
    enable row level security;


revoke all on table public.project_reports
from public, anon, authenticated;


-- 4. Report history indexes.

create index project_reports_project_history_idx

    on public.project_reports (

        project_id,

        generated_at desc,

        id desc

    );


create index project_reports_generator_idx

    on public.project_reports (

        generated_by,

        generated_at desc

    );


-- 5. Generate a unique report reference.

create function private.generate_project_report_reference(
    p_generated_at timestamptz
)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare

    v_sequence bigint;

begin

    if p_generated_at is null then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report generation timestamp is required';

    end if;


    v_sequence := nextval(
        'private.project_report_reference_seq'::regclass
    );


    return

        'RPT-'

        || to_char(

            p_generated_at at time zone 'Asia/Colombo',

            'YYYYMMDD'

        )

        || '-'

        || lpad(
            v_sequence::text,
            12,
            '0'
        );

end;
$function$;


-- 6. Calculate report content integrity hash.
--
-- Hash the UTF-8 representation of PostgreSQL JSONB.

create function private.calculate_report_content_hash(
    p_report_data jsonb
)
returns text
language sql
immutable
strict
set search_path = ''
as $function$

    select encode(

        sha256(

            convert_to(
                p_report_data::text,
                'UTF8'
            )

        ),

        'hex'

    );

$function$;


-- 7. Calculate serialized content size.

create function private.calculate_report_content_size(
    p_report_data jsonb
)
returns bigint
language sql
immutable
strict
set search_path = ''
as $function$

    select octet_length(

        convert_to(
            p_report_data::text,
            'UTF8'
        )

    )::bigint;

$function$;


-- 8. Validate complete report payload structure.

create function private.validate_report_snapshot_payload(
    p_project_id uuid,
    p_report_data jsonb
)
returns void
language plpgsql
immutable
set search_path = ''
as $function$
begin

    if p_report_data is null

       or jsonb_typeof(p_report_data)
           is distinct from 'object'

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid report payload';

    end if;


    if p_report_data ->> 'report_type'
        is distinct from 'completed_project'

    then

        raise exception
            using
                errcode = '23514',
                message = 'Invalid report type';

    end if;


    if p_report_data ->> 'project_id'
        is distinct from p_project_id::text

    or p_report_data #>> '{project,project_id}'
        is distinct from p_project_id::text

    then

        raise exception
            using
                errcode = '23514',
                message = 'Report project identity mismatch';

    end if;


    if p_report_data #>> '{project,status}'
        is distinct from 'completed'

    then

        raise exception
            using
                errcode = '23514',
                message = 'Report project is not completed';

    end if;


    if (

        p_report_data #>> '{project,overall_progress}'

    )::numeric is distinct from 100

    then

        raise exception
            using
                errcode = '23514',
                message = 'Invalid completed project progress';

    end if;


    if jsonb_typeof(p_report_data -> 'project')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'team')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'closure')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'summary')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'graphs')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'schedule_variance')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'metadata')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'activities')
        is distinct from 'array'

    or jsonb_typeof(p_report_data -> 'custom_fields')
        is distinct from 'array'

    or jsonb_typeof(p_report_data -> 'attachments')
        is distinct from 'array'

    then

        raise exception
            using
                errcode = '23514',
                message = 'Incomplete report dataset';

    end if;


    if (

        p_report_data #>>
            '{metadata,data_schema_version}'

    )::integer is distinct from 1

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Unsupported report data schema';

    end if;


    if (

        p_report_data #>>
            '{metadata,activity_count}'

    )::integer

        is distinct from

        jsonb_array_length(
            p_report_data -> 'activities'
        )

    then

        raise exception
            using
                errcode = '23514',
                message = 'Report activity count mismatch';

    end if;

end;
$function$;


-- 9. Protect and populate report inserts.
--
-- The database rebuilds the authoritative payload.
-- Caller-supplied report content and metadata
-- are not trusted.

create function private.prepare_project_report_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;

    v_project public.projects;

    v_profile public.profiles;

begin

    v_user_id :=
        private.begin_project_mutation(
            new.project_id
        );


    v_project :=
        private.require_active_project(
            new.project_id
        );


    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Reports require a completed project';

    end if;


    select p.*

    into strict v_profile

    from public.profiles p

    where p.id = v_user_id

      and p.is_active = true

      and p.role = 'project_manager';


    perform private.validate_completed_project_integrity(
        new.project_id
    );


    if new.generation_reason is not null then

        new.generation_reason :=
            nullif(
                btrim(new.generation_reason),
                ''
            );

    end if;


    if length(new.generation_reason) > 2000 then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report generation reason exceeds 2000 characters';

    end if;


    -- Build the complete authoritative dataset.

    new.report_data :=
        private.build_complete_report_payload(
            new.project_id
        );


    perform private.validate_report_snapshot_payload(

        new.project_id,

        new.report_data

    );


    -- Server-controlled identity and metadata.

    new.id := gen_random_uuid();

    new.generated_at := clock_timestamp();

    new.report_reference :=
        private.generate_project_report_reference(
            new.generated_at
        );

    new.report_type := 'completed_project';

    new.project_code := v_project.project_code;

    new.project_name := v_project.name;

    new.report_title := 'Completed Project Report';

    new.generated_by := v_user_id;

    new.generated_by_name := v_profile.full_name;

    new.generated_by_role := v_profile.role;


    new.data_schema_version :=

        (

            new.report_data #>>
                '{metadata,data_schema_version}'

        )::integer;


    -- Preserve generation metadata inside the hashed payload.

    new.report_data :=

        new.report_data

        || jsonb_build_object(

            'generation',

            jsonb_build_object(

                'report_id', new.id,

                'report_reference',
                    new.report_reference,

                'report_title',
                    new.report_title,

                'generated_at',
                    new.generated_at,

                'generated_by',
                    new.generated_by,

                'generated_by_name',
                    new.generated_by_name,

                'generated_by_role',
                    new.generated_by_role,

                'generation_reason',
                    new.generation_reason

            )

        );


    new.content_hash :=
        private.calculate_report_content_hash(
            new.report_data
        );


    new.content_size_bytes :=
        private.calculate_report_content_size(
            new.report_data
        );


    return new;

end;
$function$;


create trigger trg_10_prepare_project_report

    before insert

    on public.project_reports

    for each row

    execute function
        private.prepare_project_report_insert();


-- 10. Enforce permanent report immutability.

create function private.protect_project_report_snapshot()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin

    raise exception
        using
            errcode = '42501',
            message =
                'Generated report snapshots are immutable';

end;
$function$;


create trigger trg_10_protect_project_report

    before update or delete

    on public.project_reports

    for each row

    execute function
        private.protect_project_report_snapshot();


create trigger trg_10_protect_project_report_truncate

    before truncate

    on public.project_reports

    for each statement

    execute function
        private.protect_project_report_snapshot();


-- 11. Verify stored report integrity.
--
-- Internal verification function.
-- Does not expose report data.

create function private.verify_project_report_integrity(
    p_report_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_report public.project_reports;

begin

    select r.*

    into v_report

    from public.project_reports r

    where r.id = p_report_id;


    if not found then

        raise exception
            using
                errcode = '22023',
                message = 'Report snapshot does not exist';

    end if;


    return

        v_report.content_hash =

            private.calculate_report_content_hash(
                v_report.report_data
            )

        and

        v_report.content_size_bytes =

            private.calculate_report_content_size(
                v_report.report_data
            )

        and

        v_report.report_data #>> '{generation,report_id}'

            is not distinct from v_report.id::text

        and

        v_report.report_data #>>
            '{generation,report_reference}'

            is not distinct from
                v_report.report_reference

        and

        v_report.report_data ->> 'project_id'

            is not distinct from
                v_report.project_id::text

        and

        v_report.report_data #>>
            '{project,project_code}'

            is not distinct from
                v_report.project_code

        and

        v_report.report_data #>>
            '{project,name}'

            is not distinct from
                v_report.project_name

        and

        v_report.report_data #>>
            '{generation,generated_by}'

            is not distinct from
                v_report.generated_by::text

        and

        v_report.report_data #>>
            '{generation,generated_by_name}'

            is not distinct from
                v_report.generated_by_name

        and

        v_report.report_data #>>
            '{generation,generated_by_role}'

            is not distinct from
                v_report.generated_by_role::text

        and

        (

            v_report.report_data #>>
                '{generation,generated_at}'

        )::timestamptz

            is not distinct from
                v_report.generated_at

        and

        v_report.report_data #>>
            '{generation,generation_reason}'

            is not distinct from
                v_report.generation_reason

        and

        v_report.report_data #>>
            '{generation,report_title}'

            is not distinct from
                v_report.report_title

        and

        v_report.report_data ->> 'report_type'

            is not distinct from
                v_report.report_type

        and

        (

            v_report.report_data #>>
                '{metadata,data_schema_version}'

        )::integer

            is not distinct from
                v_report.data_schema_version;

end;
$function$;


-- 12. Internal report persistence function.
--
-- Public report generation RPC will be added
-- in the next implementation step.

create function private.persist_completed_project_report(
    p_project_id uuid,
    p_reason text default null
)
returns public.project_reports
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare

    v_report public.project_reports;

begin

    -- The BEFORE INSERT trigger handles authorization,
    -- project locking, payload construction, identity,
    -- reference generation and integrity hashing.

    insert into public.project_reports (

        project_id,

        generation_reason

    )

    values (

        p_project_id,

        p_reason

    )

    returning *

    into v_report;


    if private.verify_project_report_integrity(
        v_report.id
    ) is distinct from true then

        raise exception
            using
                errcode = '23514',
                message =
                    'Generated report failed integrity verification';

    end if;


    return v_report;

end;
$function$;


-- 13. Restrict internal report functions.

revoke all on function
    private.generate_project_report_reference(timestamptz)
from public, anon, authenticated;

revoke all on function
    private.calculate_report_content_hash(jsonb)
from public, anon, authenticated;

revoke all on function
    private.calculate_report_content_size(jsonb)
from public, anon, authenticated;

revoke all on function
    private.validate_report_snapshot_payload(uuid, jsonb)
from public, anon, authenticated;

revoke all on function
    private.prepare_project_report_insert()
from public, anon, authenticated;

revoke all on function
    private.protect_project_report_snapshot()
from public, anon, authenticated;

revoke all on function
    private.verify_project_report_integrity(uuid)
from public, anon, authenticated;

revoke all on function
    private.persist_completed_project_report(uuid, text)
from public, anon, authenticated;
