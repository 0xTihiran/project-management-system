export const PROJECT_STATUSES = {
  NOT_STARTED: "not_started",
  IN_PROGRESS: "in_progress",
  UNDER_REVIEW: "under_review",
  ON_HOLD: "on_hold",
  BLOCKED: "blocked",
  COMPLETED: "completed",
  CANCELLED: "cancelled",
} as const;

export type ProjectStatus = (typeof PROJECT_STATUSES)[keyof typeof PROJECT_STATUSES];

export const ACTIVITY_STATUSES = PROJECT_STATUSES;

export type ActivityStatus = ProjectStatus;

export const STATUS_LABELS: Record<ProjectStatus, string> = {
  not_started: "Not Started",
  in_progress: "In Progress",
  under_review: "Under Review",
  on_hold: "On Hold",
  blocked: "Blocked",
  completed: "Completed",
  cancelled: "Cancelled",
};

export const STATUS_OPTIONS = Object.entries(STATUS_LABELS).map(([value, label]) => ({
  value: value as ProjectStatus,
  label,
}));
