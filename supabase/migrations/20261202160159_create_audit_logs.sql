
create type public.audit_action_type as enum (
    'project_created',
    'project_updated',
    'project_deleted',
    'activity_created',
    'activity_updated',
    'activity_deleted',
    'activity_moved',
    'activity_reordered',
    'baseline_locked',
    'status_changed',
    'actual_date_changed',
    'progress_changed',
    'team_member_assigned',
    'team_member_removed',
    'reminder_updated',
    'attachment_added',
    'attachment_removed',
    'custom_field_updated',
    'project_completed',
    'closure_details_updated',
    'report_generated',
    'dependency_created',
    'dependency_updated',
    'dependency_removed',
    'record_created',
    'record_updated',
    'record_deleted'
);

create type public.audit_entity_type as enum (
    'project',
    'activity',
    'baseline',
    'team_member',
    'reminder',
    'attachment',
    'custom_field',
    'closure',
    'report',
    'dependency'
);

create table public.audit_logs (
    id uuid primary key
        default gen_random_uuid(),

    project_id uuid not null
        references public.projects(id)
        on delete restrict,

    project_name text not null,

    entity_type public.audit_entity_type
        not null,

    entity_id uuid not null,

    entity_name text not null,

    hierarchy_path text,

    action_type public.audit_action_type
        not null,

    changed_fields text[]
        not null default array[]::text[],

    before_data jsonb,

    after_data jsonb,

    original_planned_dates jsonb,

    reason text,

    performed_by uuid not null
        references public.profiles(id)
        on delete restrict,

    performed_by_name text not null,

    performed_by_role public.user_role
        not null,

    performed_at timestamptz
        not null default clock_timestamp(),

    transaction_id bigint
        not null default txid_current(),

    constraint audit_logs_valid_snapshot
        check (
            before_data is not null
            or after_data is not null
        )
);

create index audit_logs_project_date_idx
    on public.audit_logs (
        project_id,
        performed_at desc
    );

create index audit_logs_entity_idx
    on public.audit_logs (
        entity_type,
        entity_id,
        performed_at desc
    );

create index audit_logs_actor_idx
    on public.audit_logs (
        performed_by,
        performed_at desc
    );

create index audit_logs_action_idx
    on public.audit_logs (
        action_type,
        performed_at desc
    );

create index audit_logs_date_idx
    on public.audit_logs (
        performed_at desc
    );

create index audit_logs_transaction_idx
    on public.audit_logs (
        transaction_id
    );

alter table public.audit_logs
    enable row level security;

revoke all on table public.audit_logs
    from public, anon, authenticated;

comment on table public.audit_logs is
'Append-only project change history with actor information and record snapshots.';
