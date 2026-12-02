export const ROUTES = {
  ROOT: "/",

  LOGIN: "/login",
  FORGOT_PASSWORD: "/forgot-password",
  RESET_PASSWORD: "/reset-password",

  DASHBOARD: "/dashboard",

  PROJECTS: "/projects",
  CREATE_PROJECT: "/projects/create",
  COMPLETED_PROJECTS: "/projects/completed",

  PROJECT_DASHBOARD: "/projects/:projectId/dashboard",
  PROJECT_STAGES: "/projects/:projectId/stages",
  EDIT_PROJECT: "/projects/:projectId/edit",

  ACTIVITY_DETAILS: "/projects/:projectId/activities/:activityId",

  PROJECT_REPORT: "/projects/:projectId/report",

  REPORTS: "/reports",
  REPORT_DETAILS: "/reports/:reportId",
  REPORT_PREVIEW: "/reports/:reportId/preview",

  AUDIT_HISTORY: "/audit",
  AUDIT_EVENT: "/audit/:eventId",
  DELETED_RECORD: "/audit/deleted/:eventId",

  SETTINGS: "/settings",

  ACCESS_DENIED: "/403",
  NOT_FOUND: "*",
} as const;

export const routePaths = {
  projectDashboard: (projectId: string) => `/projects/${encodeURIComponent(projectId)}/dashboard`,

  projectStages: (projectId: string) => `/projects/${encodeURIComponent(projectId)}/stages`,

  editProject: (projectId: string) => `/projects/${encodeURIComponent(projectId)}/edit`,

  activityDetails: (projectId: string, activityId: string) =>
    `/projects/${encodeURIComponent(projectId)}/activities/${encodeURIComponent(activityId)}`,

  projectReport: (projectId: string) => `/projects/${encodeURIComponent(projectId)}/report`,

  reportDetails: (reportId: string) => `/reports/${encodeURIComponent(reportId)}`,

  reportPreview: (reportId: string) => `/reports/${encodeURIComponent(reportId)}/preview`,

  auditEvent: (eventId: string) => `/audit/${encodeURIComponent(eventId)}`,

  deletedRecord: (eventId: string) => `/audit/deleted/${encodeURIComponent(eventId)}`,
};
