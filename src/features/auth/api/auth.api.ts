
import { supabase } from '@/lib/supabase/client';
import { ApplicationError } from "@/lib/supabase/errors";

import type { LoginCredentials } from "../types/auth.types";
import { executeRpc } from '@/lib/supabase/rpc';

import {
  currentUserContextSchema,
  userProfileSchema,
  userPreferencesSchema,
  type CurrentUserContext,
  type UserProfile,
  type UserPreferences,
} from '../schemas/auth.schemas';

export function getCurrentUserContext():
  Promise<CurrentUserContext> {
  return executeRpc(
    supabase.rpc('get_current_user_context'),
    currentUserContextSchema,
  );
}

export function getMyProfile():
  Promise<UserProfile> {
  return executeRpc(
    supabase.rpc('get_my_profile'),
    userProfileSchema,
  );
}

export function getMyPreferences():
  Promise<UserPreferences> {
  return executeRpc(
    supabase.rpc('get_my_preferences'),
    userPreferencesSchema,
  );
}

export async function signInWithPassword(
  credentials: LoginCredentials,
) {
  const { data, error } =
    await supabase.auth.signInWithPassword({
      email: credentials.email.trim(),
      password: credentials.password,
    });

  if (error) {
    let message =
      "Unable to sign in. Please try again.";

    switch (error.code) {
      case "invalid_credentials":
        message = "Incorrect email address or password.";
        break;

      case "email_not_confirmed":
        message = "Your email address has not been confirmed.";
        break;

      case "user_banned":
        message = "Your account is unavailable. Contact your administrator.";
        break;

      case "over_request_rate_limit":
        message = "Too many sign-in attempts. Please try again later.";
        break;
    }

    throw new ApplicationError(message, {
      kind: "authentication",
      code: error.code,
      status: error.status,
      cause: error,
    });
  }

  if (!data.session || !data.user) {
    throw new ApplicationError(
      "A valid authentication session could not be established.",
      {
        kind: "authentication",
      },
    );
  }

  return data;
}

export async function signOutSession(): Promise<void> {
  const { error } = await supabase.auth.signOut({
    scope: "local",
  });

  if (error) {
    throw new ApplicationError(
      "Unable to complete sign-out. Please try again.",
      {
        kind: "authentication",
        code: error.code,
        status: error.status,
        cause: error,
      },
    );
  }
}
