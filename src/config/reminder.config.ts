const configuredReminderDays = Number(import.meta.env.VITE_DEFAULT_REMINDER_DAYS);

const defaultReminderDays =
  Number.isInteger(configuredReminderDays) &&
  configuredReminderDays > 0 &&
  configuredReminderDays <= 365
    ? configuredReminderDays
    : 7;

export const REMINDER_CONFIG = {
  enabledByDefault: true,

  defaultDays: defaultReminderDays,

  availablePeriods: [1, 3, 7, 14, 30],

  minimumCustomDays: 1,

  maximumCustomDays: 365,

  position: "bottom-right",

  showProjectReminders: true,

  showActivityReminders: false,

  showCompletedProjectReminders: false,

  showCancelledProjectReminders: false,

  maximumVisibleNotifications: 3,

  displayOncePerSession: true,
} as const;
