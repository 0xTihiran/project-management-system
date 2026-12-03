
-- ============================================================
-- Secure completed project report RPC functions
-- Authorization, preview consistency, generation and retrieval.
-- ============================================================


-- 1. Require authorized project report access.

create function private.require_report_project_access(
    p_project_id uuid
)
returns public.projects
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
    v_project public.projects;
begin

    perform private.require_active_user();

    if p_project_id is null

       or not coalesce(
           private.can_access_project(p_project_id),
           false
       )

    then

        raise exception
            using
                errcode = '42501',
                message = 'Project report access denied';

    end if;

    v_project :=
        private.require_active_project(p_project_id);

    return v_project;

end;
$function$;


-- 2. Require access to a specific stored report.
--
-- Missing and unauthorized reports return the same error
-- to avoid exposing report existence.

create function private.require_accessible_project_report(
    p_report_id uuid
)
returns public.project_reports
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
    v_report public.project_reports;
begin

    perform private.require_active_user();

    select r.*
    into v_report
    from public.project_reports r
    where r.id = p_report_id
      and private.can_access_project(r.project_id);

    if not found then

        raise exception
            using
                errcode = '42501',
                message = 'Project report access denied';

    end if;

    return v_report;

end;
$function$;


-- 3. Format stored report metadata.
--
-- Large report content is excluded unless explicitly requested.

create function private.build_project_report_response(
    p_report public.project_reports,
    p_include_data boolean default false
)
returns jsonb
language plpgsql
stable
set search_path = ''
as $function$
declare
    v_result jsonb;
begin

    v_result := jsonb_build_object(

        'report_id', p_report.id,

        'project_id', p_report.project_id,

        'report_reference',
            p_report.report_reference,

        'report_type',
            p_report.report_type,

        'report_title',
            p_report.report_title,

        'project_code',
            p_report.project_code,

        'project_name',
            p_report.project_name,

        'generated_by',
            p_report.generated_by,

        'generated_by_name',
            p_report.generated_by_name,

        'generated_by_role',
            p_report.generated_by_role,

        'generated_at',
            p_report.generated_at,

        'generation_reason',
            p_report.generation_reason,

        'content_hash',
            p_report.content_hash,

        'content_size_bytes',
            p_report.content_size_bytes,

        'data_schema_version',
            p_report.data_schema_version,

        'is_immutable', true

    );

    if p_include_data then

        v_result := v_result || jsonb_build_object(

            'report_data',
                p_report.report_data

        );

    end if;

    return v_result;

end;
$function$;


-- 4. Public report eligibility RPC.

create function public.get_project_report_eligibility(
    p_project_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_project public.projects;

    v_can_manage boolean;

    v_is_eligible boolean := false;

    v_report_count bigint;

    v_latest_report jsonb;

    v_blockers jsonb := '[]'::jsonb;

begin

    v_project :=
        private.require_report_project_access(
            p_project_id
        );

    v_can_manage := coalesce(

        private.can_manage_project(p_project_id),

        false

    );


    if v_project.status <> 'completed' then

        v_blockers := jsonb_build_array(

            jsonb_build_object(

                'code', 'project_not_completed',

                'message',
                    'Reports require a completed project'

            )

        );

    else

        begin

            perform
                private.validate_completed_project_integrity(
                    p_project_id
                );

            v_is_eligible := true;

        exception

            when sqlstate '23514'
              or sqlstate '22023'

            then

                v_blockers := jsonb_build_array(

                    jsonb_build_object(

                        'code',
                            'project_integrity_failed',

                        'message',
                            'Completed project integrity validation failed'

                    )

                );

        end;

    end if;


    select count(*)
    into v_report_count
    from public.project_reports r
    where r.project_id = p_project_id;


    select private.build_project_report_response(
        r,
        false
    )
    into v_latest_report
    from public.project_reports r
    where r.project_id = p_project_id
    order by r.generated_at desc, r.id desc
    limit 1;


    return jsonb_build_object(

        'project_id', p_project_id,

        'project_code', v_project.project_code,

        'project_name', v_project.name,

        'project_status', v_project.status,

        'is_eligible', v_is_eligible,

        'can_preview', v_is_eligible,

        'can_generate',
            v_is_eligible and v_can_manage,

        'can_view_history', true,

        'can_manage_project', v_can_manage,

        'report_count', v_report_count,

        'has_reports', v_report_count > 0,

        'latest_report', v_latest_report,

        'blocker_count',
            jsonb_array_length(v_blockers),

        'blockers', v_blockers

    );

end;
$function$;


-- 5. Public report preview RPC.
--
-- Preview does not create a permanent report.
-- Snapshot token is issued only to authorized PMs.

create function public.preview_completed_project_report(
    p_project_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_project public.projects;

    v_report_data jsonb;

    v_can_manage boolean;

    v_snapshot_token text;

begin

    v_project :=
        private.require_report_project_access(
            p_project_id
        );

    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report preview requires a completed project';

    end if;


    v_report_data :=
        private.build_complete_report_payload(
            p_project_id
        );


    perform private.validate_report_snapshot_payload(

        p_project_id,

        v_report_data

    );


    v_can_manage := coalesce(

        private.can_manage_project(p_project_id),

        false

    );


    if v_can_manage then

        v_snapshot_token :=
            private.calculate_report_content_hash(
                v_report_data
            );

    end if;


    return jsonb_build_object(

        'project_id', p_project_id,

        'is_preview', true,

        'is_persisted', false,

        'can_generate', v_can_manage,

        'previewed_at', statement_timestamp(),

        'snapshot_token', v_snapshot_token,

        'report_data', v_report_data

    );

end;
$function$;


-- 6. Public permanent report generation RPC.
--
-- The preview token must match current report content.
-- The project mutation lock serializes supported
-- project mutations and report generation.

create function public.generate_completed_project_report(
    p_project_id uuid,
    p_expected_snapshot_token text,
    p_reason text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare

    v_user_id uuid;

    v_project public.projects;

    v_current_data jsonb;

    v_current_token text;

    v_report public.project_reports;

begin

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );


    v_project :=
        private.require_active_project(
            p_project_id
        );


    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report generation requires a completed project';

    end if;


    if p_expected_snapshot_token is null

       or p_expected_snapshot_token
          !~ '^[0-9a-f]{64}$'

    then

        raise exception
            using
                errcode = '22023',
                message = 'A valid report preview token is required';

    end if;


    v_current_data :=
        private.build_complete_report_payload(
            p_project_id
        );


    v_current_token :=
        private.calculate_report_content_hash(
            v_current_data
        );


    if v_current_token
        is distinct from p_expected_snapshot_token

    then

        raise exception
            using
                errcode = '40001',
                message =
                    'Report content changed. Refresh the report preview.';

    end if;


    v_report :=
        private.persist_completed_project_report(

            p_project_id,

            p_reason

        );


    -- Verify that the actual persisted content matches
    -- the preview, excluding new generation metadata.
    --
    -- This also protects against report-relevant changes
    -- outside the normal project mutation lock.

    if (

        v_report.report_data - 'generation'

    ) is distinct from v_current_data

    or private.calculate_report_content_hash(

        v_report.report_data - 'generation'

    ) is distinct from p_expected_snapshot_token

    then

        raise exception
            using
                errcode = '40001',
                message =
                    'Report content changed during generation. Refresh the preview.';

    end if;


    return private.build_project_report_response(

        v_report,

        true

    )

    || jsonb_build_object(

        'generated', true,

        'is_preview', false,

        'is_persisted', true,

        'integrity_verified', true

    );

end;
$function$;


-- 7. Public stored report retrieval RPC.
--
-- Retrieve historical content, not current project data.

create function public.get_project_report(
    p_report_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_report public.project_reports;

begin

    v_report :=
        private.require_accessible_project_report(
            p_report_id
        );


    if private.verify_project_report_integrity(
        v_report.id
    ) is distinct from true

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Stored report integrity verification failed';

    end if;


    return private.build_project_report_response(

        v_report,

        true

    )

    || jsonb_build_object(

        'is_preview', false,

        'is_persisted', true,

        'integrity_verified', true

    );

end;
$function$;


-- 8. Public project report history RPC.
--
-- Return metadata only.
-- Stable ordering supports deterministic pagination.

create function public.list_project_reports(
    p_project_id uuid,
    p_limit integer default 20,
    p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_project public.projects;

    v_total_count bigint;

    v_reports jsonb;

begin

    v_project :=
        private.require_report_project_access(
            p_project_id
        );


    if p_limit is null

       or p_limit < 1

       or p_limit > 100

    then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report page size must be between 1 and 100';

    end if;


    if p_offset is null or p_offset < 0 then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report page offset must be nonnegative';

    end if;


    select count(*)

    into v_total_count

    from public.project_reports r

    where r.project_id = p_project_id;


    select coalesce(

        jsonb_agg(

            private.build_project_report_response(
                q.report_row,
                false
            )

            order by q.generated_at desc, q.id desc

        ),

        '[]'::jsonb

    )

    into v_reports

    from (

        select

            r as report_row,

            r.generated_at,

            r.id

        from public.project_reports r

        where r.project_id = p_project_id

        order by r.generated_at desc, r.id desc

        limit p_limit

        offset p_offset

    ) q;


    return jsonb_build_object(

        'project_id', p_project_id,

        'project_name', v_project.name,

        'total_count', v_total_count,

        'returned_count',
            jsonb_array_length(v_reports),

        'limit', p_limit,

        'offset', p_offset,

        'has_more',

            p_offset::bigint
            + jsonb_array_length(v_reports)
            < v_total_count,

        'reports', v_reports

    );

end;
$function$;


-- 9. Public report integrity verification RPC.

create function public.verify_project_report(
    p_report_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare

    v_report public.project_reports;

    v_is_valid boolean;

begin

    v_report :=
        private.require_accessible_project_report(
            p_report_id
        );


    v_is_valid := coalesce(

        private.verify_project_report_integrity(
            v_report.id
        ),

        false

    );


    return jsonb_build_object(

        'report_id', v_report.id,

        'project_id', v_report.project_id,

        'report_reference',
            v_report.report_reference,

        'content_hash',
            v_report.content_hash,

        'algorithm', 'SHA-256',

        'integrity_valid', v_is_valid,

        'verified_at', statement_timestamp()

    );

end;
$function$;


-- 10. Restrict private helpers.

revoke all on function
    private.require_report_project_access(uuid)
from public, anon, authenticated;

revoke all on function
    private.require_accessible_project_report(uuid)
from public, anon, authenticated;

revoke all on function
    private.build_project_report_response(
        public.project_reports,
        boolean
    )
from public, anon, authenticated;


-- 11. Restrict public RPC execution until Phase 04G.
--
-- Public schema placement does not imply public access.
-- Explicit authenticated grants will be introduced
-- during the dedicated RLS and authorization phase.

revoke all on function
    public.get_project_report_eligibility(uuid)
from public, anon, authenticated;

revoke all on function
    public.preview_completed_project_report(uuid)
from public, anon, authenticated;

revoke all on function
    public.generate_completed_project_report(
        uuid, text, text
    )
from public, anon, authenticated;

revoke all on function
    public.get_project_report(uuid)
from public, anon, authenticated;

revoke all on function
    public.list_project_reports(
        uuid, integer, integer
    )
from public, anon, authenticated;

revoke all on function
    public.verify_project_report(uuid)
from public, anon, authenticated;
