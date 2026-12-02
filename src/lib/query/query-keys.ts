export const queryKeys = {
  auth: {
    profile: ["auth", "profile"] as const,
  },

  portfolio: {
    all: ["portfolio"] as const,
    metrics: ["portfolio", "metrics"] as const,
  },

  projects: {
    all: ["projects"] as const,

    list: () => ["projects", "list"] as const,

    detail: (projectId: string) => ["projects", "detail", projectId] as const,

    dashboard: (projectId: string) => ["projects", "dashboard", projectId] as const,
  },

  activities: {
    all: ["activities"] as const,

    project: (projectId: string) => ["activities", "project", projectId] as const,

    detail: (activityId: string) => ["activities", "detail", activityId] as const,
  },

  team: {
    project: (projectId: string) => ["team", "project", projectId] as const,
  },

  reminders: {
    all: ["reminders"] as const,

    project: (projectId: string) => ["reminders", "project", projectId] as const,
  },

  notifications: {
    all: ["notifications"] as const,
  },

  reports: {
    all: ["reports"] as const,

    project: (projectId: string) => ["reports", "project", projectId] as const,

    detail: (reportId: string) => ["reports", "detail", reportId] as const,
  },

  audit: {
    all: ["audit"] as const,

    project: (projectId: string) => ["audit", "project", projectId] as const,

    event: (eventId: string) => ["audit", "event", eventId] as const,
  },

  attachments: {
    project: (projectId: string) => ["attachments", "project", projectId] as const,

    activity: (activityId: string) => ["attachments", "activity", activityId] as const,
  },

  preferences: {
    all: ["preferences"] as const,
  },
} as const;
