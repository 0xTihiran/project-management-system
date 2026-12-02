export const DASHBOARD_CONFIG = {
  portfolio: {
    showTotalProjects: true,
    showCompletedProjects: true,
    showInProgressProjects: true,
    showDueSoonProjects: true,
    showOverdueProjects: true,
    showOverallProgress: true,
  },

  project: {
    showProgress: true,
    showStageSummary: true,
    showSubPartSummary: true,
    showPlannedActualChart: true,
    showStageProgressChart: true,
    showStatusDistribution: true,
    showUpcomingActivities: true,
    showOverdueActivities: true,
    showProjectDeadline: true,
    showProjectTeam: true,

    showScheduleVarianceChart: false,
    showScheduleVarianceValues: false,
  },

  stageRegister: {
    showPlannedDates: true,
    showActualDates: true,
    showScheduleHealth: true,
    showVarianceColumn: false,
  },

  pagination: {
    defaultPageSize: 12,
    availablePageSizes: [12, 24, 48],
  },
} as const;
