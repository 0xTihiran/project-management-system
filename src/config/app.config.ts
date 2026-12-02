export const APP_CONFIG = {
  name: import.meta.env.VITE_APP_NAME || "Project Management System",

  shortName: "PMS",

  version: import.meta.env.VITE_APP_VERSION || "4.1.0",

  description: "Project tracking, schedule management, audit history and completion reporting.",

  url: import.meta.env.VITE_APP_URL || "http://localhost:5173",

  timezone: import.meta.env.VITE_APP_TIMEZONE || "Asia/Colombo",

  locale: "en-GB",

  dateFormat: "dd MMM yyyy",

  dateTimeFormat: "dd MMM yyyy, hh:mm a",
} as const;
