
create table public.project_closure_details (
    project_id uuid primary key
        references public.projects(id)
        on delete restrict,

    executive_summary text,

    achievements text,

    challenges text,

    lessons_learned text,

    recommendations text,

    final_remarks text,

    closed_by uuid not null
        references public.profiles(id)
        on delete restrict,

    closed_at timestamptz
        not null default now(),

    updated_by uuid not null
        references public.profiles(id)
        on delete restrict,

    updated_at timestamptz
        not null default now()
);

create index project_closure_closed_by_idx
    on public.project_closure_details (
        closed_by
    );

comment on table public.project_closure_details is
'Manually recorded project closure information for completed project reports.';

alter table public.project_closure_details
    enable row level security;

revoke all on table public.project_closure_details
    from public, anon, authenticated;
