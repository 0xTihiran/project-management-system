export const REPORT_CONFIG = {
  completedProjectsOnly: true,

  enableVersionHistory: true,

  preservePreviousVersions: true,

  immutableSnapshots: true,

  enablePdfExport: true,

  enableExcelExport: true,

  includeExecutiveSummary: true,

  includeProjectInformation: true,

  includeProjectTeam: true,

  includeActivityRegister: true,

  includePlannedActualChart: true,

  includeScheduleVarianceChart: true,

  includeScheduleVarianceTable: true,

  includePerformanceAnalysis: true,

  includeDeletedActivityHistory: true,

  includeAuditSummary: true,

  includeLessonsLearned: true,

  includeRecommendations: true,

  pdf: {
    pageSize: "A4",
    orientation: "portrait",
    theme: "light",
  },

  excel: {
    worksheets: [
      "Summary",
      "Team",
      "Activity Register",
      "Schedule Analysis",
      "Performance",
      "Lessons Learned",
      "Audit Summary",
      "Metadata",
    ],
  },
} as const;
