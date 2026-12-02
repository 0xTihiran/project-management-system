/// <reference types="vite/client" />

interface ImportMetaEnv {
  readonly VITE_APP_NAME: string;
  readonly VITE_APP_VERSION: string;
  readonly VITE_APP_URL: string;
  readonly VITE_APP_TIMEZONE: string;

  readonly VITE_SUPABASE_URL: string;
  readonly VITE_SUPABASE_PUBLISHABLE_KEY: string;

  readonly VITE_DEFAULT_THEME: "light" | "dark" | "system";
  readonly VITE_DEFAULT_REMINDER_DAYS: string;
}

interface ImportMeta {
  readonly env: ImportMetaEnv;
}
