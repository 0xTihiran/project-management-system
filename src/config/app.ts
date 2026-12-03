
export const APP_CONFIG = {
  name: 'Project Management System',
  shortName: 'PMS',

  locale: 'en-LK',
  timeZone: 'Asia/Colombo',

  dateFormat: 'dd MMM yyyy',

  pagination: {
    defaultPageSize: 12,
    pageSizeOptions: [12, 24, 48],
    maxPageSize: 100,
  },

  attachments: {
    bucket: 'project-attachments',
    maxFileSizeBytes: 25 * 1024 * 1024,
    reservationLifetimeMinutes: 30,
  },

  notifications: {
    defaultReminderDays: 7,
    maxDeadlineNotifications: 20,
  },
} as const;
