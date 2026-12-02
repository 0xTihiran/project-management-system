
-- Application user roles.

create type public.user_role as enum (
    'project_manager',
    'technical_evaluation_team'
);

-- Project and activity workflow statuses.

create type public.project_status as enum (
    'not_started',
    'in_progress',
    'under_review',
    'on_hold',
    'blocked',
    'completed',
    'cancelled'
);

create type public.activity_status as enum (
    'not_started',
    'in_progress',
    'under_review',
    'on_hold',
    'blocked',
    'completed',
    'cancelled'
);

-- Project and activity priorities.

create type public.priority_level as enum (
    'low',
    'medium',
    'high',
    'critical'
);

-- Computed schedule health classifications.

create type public.schedule_health as enum (
    'on_track',
    'due_soon',
    'due_today',
    'overdue',
    'completed',
    'cancelled'
);

-- Application appearance preferences.

create type public.theme_mode as enum (
    'light',
    'dark',
    'system'
);
