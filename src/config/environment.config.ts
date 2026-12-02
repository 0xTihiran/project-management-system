import { z } from "zod";

/**
 * Checks whether a Supabase API key is suitable
 * for use in the browser.
 *
 * Supports modern publishable keys and
 * legacy anon JWT keys.
 */
function isPublicSupabaseKey(key: string): boolean {
  if (key.startsWith("sb_publishable_")) {
    return key.length > "sb_publishable_".length;
  }

  if (!key.startsWith("eyJ")) {
    return false;
  }

  try {
    const parts = key.split(".");

    if (parts.length !== 3) {
      return false;
    }

    const base64 = parts[1].replace(/-/g, "+").replace(/_/g, "/");

    const padded = base64.padEnd(Math.ceil(base64.length / 4) * 4, "=");

    const payload = JSON.parse(atob(padded)) as {
      role?: string;
    };

    return payload.role === "anon";
  } catch {
    return false;
  }
}

/**
 * Validates all application environment variables.
 */
const environmentSchema = z.object({
  VITE_APP_NAME: z.string().min(1).default("Project Management System"),

  VITE_APP_VERSION: z.string().default("4.1.0"),

  VITE_APP_URL: z.url().default("http://localhost:5173"),

  VITE_APP_TIMEZONE: z.string().min(1).default("Asia/Colombo"),

  VITE_SUPABASE_URL: z.url().refine(
    (value) => {
      const url = new URL(value);

      const isLocal = ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);

      return url.protocol === "https:" || (isLocal && url.protocol === "http:");
    },
    {
      message: "Supabase must use HTTPS unless running locally.",
    },
  ),

  VITE_SUPABASE_PUBLISHABLE_KEY: z.string().trim().min(1).refine(isPublicSupabaseKey, {
    message: "A Supabase publishable key or legacy anon key is required.",
  }),

  VITE_DEFAULT_THEME: z.enum(["light", "dark", "system"]).default("system"),

  VITE_DEFAULT_REMINDER_DAYS: z.coerce.number().int().min(1).max(365).default(7),
});

const result = environmentSchema.safeParse(import.meta.env);

if (!result.success) {
  const invalidFields = result.error.issues.map((issue) => issue.path.join(".")).join(", ");

  throw new Error(`Invalid PMS environment configuration: ${invalidFields}`);
}

export const ENV = Object.freeze(result.data);

export type AppEnvironment = z.infer<typeof environmentSchema>;

export const IS_DEVELOPMENT = import.meta.env.DEV;

export const IS_PRODUCTION = import.meta.env.PROD;

export const IS_CLOUD_MODE = import.meta.env.MODE === "cloud";

export const DATABASE_ENVIRONMENT = ["localhost", "127.0.0.1", "[::1]"].includes(
  new URL(ENV.VITE_SUPABASE_URL).hostname,
)
  ? "local"
  : "cloud";
