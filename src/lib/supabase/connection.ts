import { ENV, DATABASE_ENVIRONMENT } from "@/config/environment.config";

export interface ConnectionResult {
  connected: boolean;
  environment: "local" | "cloud";
  message: string;
  latencyMs: number | null;
  statusCode: number | null;
  checkedAt: string;
}

/**
 * Verifies whether the Supabase Auth API
 * is reachable.
 *
 * This operation does not modify database records.
 */
export async function checkSupabaseConnection(): Promise<ConnectionResult> {
  const controller = new AbortController();

  const startedAt = performance.now();

  const timeout = window.setTimeout(() => controller.abort(), 10000);

  try {
    const baseUrl = ENV.VITE_SUPABASE_URL.replace(/\/+$/, "");

    const response = await fetch(`${baseUrl}/auth/v1/health`, {
      method: "GET",

      headers: {
        apikey: ENV.VITE_SUPABASE_PUBLISHABLE_KEY,
      },

      signal: controller.signal,

      cache: "no-store",
    });

    const latencyMs = Math.round(performance.now() - startedAt);

    if (!response.ok) {
      return {
        connected: false,

        environment: DATABASE_ENVIRONMENT,

        message: `Supabase returned HTTP ${response.status}.`,

        latencyMs,

        statusCode: response.status,

        checkedAt: new Date().toISOString(),
      };
    }

    return {
      connected: true,

      environment: DATABASE_ENVIRONMENT,

      message: "Supabase Auth endpoint is reachable.",

      latencyMs,

      statusCode: response.status,

      checkedAt: new Date().toISOString(),
    };
  } catch (error) {
    const timedOut = controller.signal.aborted;

    return {
      connected: false,

      environment: DATABASE_ENVIRONMENT,

      message: timedOut
        ? "Connection timed out after 10 seconds."
        : error instanceof Error
          ? error.message
          : "Unable to reach Supabase.",

      latencyMs: null,

      statusCode: null,

      checkedAt: new Date().toISOString(),
    };
  } finally {
    window.clearTimeout(timeout);
  }
}
