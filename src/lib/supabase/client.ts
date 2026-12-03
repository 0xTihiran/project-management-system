
import { createClient } from "@supabase/supabase-js";

import { ENV, DATABASE_ENVIRONMENT } from "@/config/environment.config";

import type { Database } from "@/types/database.types";

/**
 * Centralized, type-safe Supabase client for PMS.
 *
 * All frontend features must use this instance.
 */
export const supabase = createClient<Database>(
  ENV.VITE_SUPABASE_URL,
  ENV.VITE_SUPABASE_PUBLISHABLE_KEY,
  {
    auth: {
      persistSession: true,

      autoRefreshToken: true,

      detectSessionInUrl: true,

      flowType: "pkce",

      storageKey: `pms-${DATABASE_ENVIRONMENT}-auth`,
    },

    db: {
      schema: "public",
    },

    global: {
      headers: {
        "X-Client-Info": `pms/${ENV.VITE_APP_VERSION}`,
      },
    },
  },
);
