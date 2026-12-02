export const SCHEDULE_HEALTH = {
  ON_TRACK: "on_track",
  DUE_SOON: "due_soon",
  DUE_TODAY: "due_today",
  OVERDUE: "overdue",
  COMPLETED: "completed",
  CANCELLED: "cancelled",
} as const;

export type ScheduleHealth = (typeof SCHEDULE_HEALTH)[keyof typeof SCHEDULE_HEALTH];

export const SCHEDULE_HEALTH_LABELS: Record<ScheduleHealth, string> = {
  on_track: "On Track",
  due_soon: "Due Soon",
  due_today: "Due Today",
  overdue: "Overdue",
  completed: "Completed",
  cancelled: "Cancelled",
};
