
-- ============================================================
-- Completed project report and Audit History integration
-- ============================================================


-- 1. Ensure one generation audit event per report.

create unique index audit_logs_report_generation_unique_idx

    on public.audit_logs (entity_id)

    where entity_type = 'report'
      and action_type = 'report_generated';


-- 2. Support efficient project report audit history retrieval.

create index audit_logs_project_report_history_idx

    on public.audit_logs (

        project_id,

        performed_at desc,

        id desc

    )

    where entity_type = 'report'
      and action_type = 'report_generated';


-- 3. Automatically audit every persisted report.
--
-- Store report metadata rather than duplicating report_data.
-- Reuse the established Audit History writer.

create function private.audit_project_report_generation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare

    v_actor uuid;

    v_after jsonb;

begin

    v_actor := private.require_active_user();


    if v_actor is distinct from new.generated_by then

        raise exception
            using
                errcode = '42501',
                message = 'Report generation actor mismatch';

    end if;


    v_after := jsonb_build_object(

        'report_id', new.id,

        'project_id', new.project_id,

        'project_code', new.project_code,

        'project_name', new.project_name,

        'report_reference', new.report_reference,

        'report_type', new.report_type,

        'report_title', new.report_title,

        'content_hash', new.content_hash,

        'content_size_bytes', new.content_size_bytes,

        'data_schema_version', new.data_schema_version,

        'generated_by', new.generated_by,

        'generated_by_name', new.generated_by_name,

        'generated_by_role', new.generated_by_role,

        'generated_at', new.generated_at,

        'generation_reason', new.generation_reason,

        'overall_progress',

            new.report_data #>
                '{summary,overall_progress}',

        'planned_completion_date',

            new.report_data #>
                '{summary,planned_completion_date}',

        'actual_completion_date',

            new.report_data #>
                '{summary,actual_completion_date}',

        'completion_variance_days',

            new.report_data #>
                '{summary,completion_variance_days}',

        'is_immutable', true

    );


    perform private.write_audit_log(

        new.project_id,

        'report',

        new.id,

        new.report_reference,

        'report_generated',

        null,

        v_after,

        null,

        jsonb_build_object(

            'planned_start_date',

                new.report_data #>
                    '{summary,planned_start_date}',

            'planned_completion_date',

                new.report_data #>
                    '{summary,planned_completion_date}'

        ),

        coalesce(

            new.generation_reason,

            'Completed project report generated'

        )

    );


    -- Confirm that the audit event was recorded.
    -- Any failure aborts the entire report transaction.

    if not exists (

        select 1

        from public.audit_logs a

        where a.project_id = new.project_id

          and a.entity_type = 'report'

          and a.entity_id = new.id

          and a.action_type = 'report_generated'

          and a.performed_by = new.generated_by

          and a.after_data ->> 'report_reference'
              = new.report_reference

          and a.after_data ->> 'content_hash'
              = new.content_hash

    ) then

        raise exception
            using
                errcode = '23514',
                message = 'Report generation audit recording failed';

    end if;


    return new;

end;
$function$;


-- 4. Attach automatic report generation audit trigger.

create trigger trg_20_audit_project_report_generation

    after insert

    on public.project_reports

    for each row

    execute function
        private.audit_project_report_generation();


-- 5. Retrieve the generation audit event for a report.
--
-- Access follows the same authorization rules as
-- stored report retrieval.

create function public.get_project_report_audit(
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

    v_audit public.audit_logs;

    v_has_audit boolean;

begin

    v_report :=
        private.require_accessible_project_report(
            p_report_id
        );


    select a.*

    into v_audit

    from public.audit_logs a

    where a.project_id = v_report.project_id

      and a.entity_type = 'report'

      and a.entity_id = v_report.id

      and a.action_type = 'report_generated';


    v_has_audit := found;


    return jsonb_build_object(

        'report_id', v_report.id,

        'project_id', v_report.project_id,

        'report_reference',
            v_report.report_reference,

        'has_generation_audit', v_has_audit,

        'audit_integrity_valid',

            case

                when not v_has_audit then false

                else coalesce(

                    v_audit.performed_by
                        = v_report.generated_by

                    and v_audit.performed_by_role
                        = v_report.generated_by_role

                    and v_audit.after_data
                        ->> 'report_reference'
                        = v_report.report_reference

                    and v_audit.after_data
                        ->> 'content_hash'
                        = v_report.content_hash,

                    false

                )

            end,

        'audit',

            case

                when not v_has_audit then null

                else jsonb_build_object(

                    'audit_id', v_audit.id,

                    'entity_type',
                        v_audit.entity_type,

                    'entity_id',
                        v_audit.entity_id,

                    'entity_name',
                        v_audit.entity_name,

                    'action_type',
                        v_audit.action_type,

                    'project_name',
                        v_audit.project_name,

                    'performed_by',
                        v_audit.performed_by,

                    'performed_by_name',
                        v_audit.performed_by_name,

                    'performed_by_role',
                        v_audit.performed_by_role,

                    'performed_at',
                        v_audit.performed_at,

                    'reason',
                        v_audit.reason,

                    'transaction_id',
                        v_audit.transaction_id,

                    'after_data',
                        v_audit.after_data,

                    'original_planned_dates',
                        v_audit.original_planned_dates

                )

            end

    );

end;
$function$;


-- 6. Extend report history metadata.
--
-- Preserve the existing function signature.
-- Include audit traceability without loading report_data.

create or replace function private.build_project_report_response(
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

    v_audit_id uuid;

begin

    select a.id

    into v_audit_id

    from public.audit_logs a

    where a.project_id = p_report.project_id

      and a.entity_type = 'report'

      and a.entity_id = p_report.id

      and a.action_type = 'report_generated';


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

        'is_immutable', true,

        'generation_audit_id', v_audit_id,

        'has_generation_audit',
            v_audit_id is not null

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


-- 7. Restrict function execution.
-- Authenticated public RPC grants remain deferred to 04G.

revoke all on function
    private.audit_project_report_generation()
from public, anon, authenticated;

revoke all on function
    private.build_project_report_response(
        public.project_reports,
        boolean
    )
from public, anon, authenticated;

revoke all on function
    public.get_project_report_audit(uuid)
from public, anon, authenticated;
