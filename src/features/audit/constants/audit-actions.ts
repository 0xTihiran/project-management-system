export const AUDIT_ACTIONS = {
  PROJECT_CREATED: "project_created",
  PROJECT_UPDATED: "project_updated",
  PROJECT_DELETED: "project_deleted",

  ACTIVITY_CREATED: "activity_created",
  ACTIVITY_UPDATED: "activity_updated",
  ACTIVITY_DELETED: "activity_deleted",

  ACTIVITY_MOVED: "activity_moved",
  ACTIVITY_REORDERED: "activity_reordered",

  BASELINE_LOCKED: "baseline_locked",

  STATUS_CHANGED: "status_changed",
  ACTUAL_DATE_CHANGED: "actual_date_changed",
  PROGRESS_CHANGED: "progress_changed",

  TEAM_MEMBER_ASSIGNED: "team_member_assigned",
  TEAM_MEMBER_REMOVED: "team_member_removed",

  REMINDER_UPDATED: "reminder_updated",

  ATTACHMENT_ADDED: "attachment_added",
  ATTACHMENT_REMOVED: "attachment_removed",

  CUSTOM_FIELD_UPDATED: "custom_field_updated",

  PROJECT_COMPLETED: "project_completed",

  CLOSURE_DETAILS_UPDATED: "closure_details_updated",

  REPORT_GENERATED: "report_generated",
} as const;

export type AuditAction = (typeof AUDIT_ACTIONS)[keyof typeof AUDIT_ACTIONS];

export const AUDIT_ENTITY_TYPES = {
  PROJECT: "project",
  ACTIVITY: "activity",
  BASELINE: "baseline",
  TEAM_MEMBER: "team_member",
  REMINDER: "reminder",
  ATTACHMENT: "attachment",
  CUSTOM_FIELD: "custom_field",
  CLOSURE: "closure",
  REPORT: "report",
} as const;

export type AuditEntityType = (typeof AUDIT_ENTITY_TYPES)[keyof typeof AUDIT_ENTITY_TYPES];
