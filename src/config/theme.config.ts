export const THEME_MODES = {
  LIGHT: "light",
  DARK: "dark",
  SYSTEM: "system",
} as const;

export type ThemeMode = (typeof THEME_MODES)[keyof typeof THEME_MODES];

const configuredTheme = import.meta.env.VITE_DEFAULT_THEME;

const defaultTheme: ThemeMode =
  configuredTheme === "light" || configuredTheme === "dark" || configuredTheme === "system"
    ? configuredTheme
    : "system";

export const THEME_CONFIG = {
  defaultTheme,

  storageKey: "pms-theme",

  transitionDuration: 250,

  colors: {
    light: {
      background: "#F5F7FB",
      surface: "#FFFFFF",
      foreground: "#172033",
      border: "#E2E8F0",

      blue: "#E4EDFF",
      purple: "#EDE9FE",
      green: "#DCFCE7",
      amber: "#FFF3D6",
      red: "#FFE4E6",
      cyan: "#CFFAFE",
    },

    dark: {
      background: "#090E1A",
      surface: "#141E30",
      foreground: "#F1F5F9",
      border: "#29364B",

      blue: "#172D57",
      purple: "#302450",
      green: "#103B35",
      amber: "#48341A",
      red: "#452333",
      cyan: "#153744",
    },
  },
} as const;
