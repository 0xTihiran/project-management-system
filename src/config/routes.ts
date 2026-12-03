
export const ROUTES = {
  root: "/",
  login: "/login",
  dashboard: "/dashboard",
  projects: "/projects",
  createProject: "/projects/new",
  projectDetails: "/projects/:projectId",
  editProject: "/projects/:projectId/edit",
  activityDetails:
    "/projects/:projectId/activities/:activityId",
  projectReports: "/projects/:projectId/reports",
  reports: "/reports",
  auditHistory: "/audit-history",
  settings: "/settings",
} as const;

export const routePaths = {
  projectDetails: (projectId: string) =>
    `/projects/${encodeURIComponent(projectId)}`,

  editProject: (projectId: string) =>
    `/projects/${encodeURIComponent(projectId)}/edit`,

  activityDetails: (
    projectId: string,
    activityId: string,
  ) =>
    `/projects/${encodeURIComponent(projectId)}/activities/${encodeURIComponent(activityId)}`,

  projectReports: (projectId: string) =>
    `/projects/${encodeURIComponent(projectId)}/reports`,
} as const;
