
import type { Session, User } from "@supabase/supabase-js";

import type {
  CurrentUserContext,
  UserProfile,
  UserPreferences,
  UserPermissions,
} from "../schemas/auth.schemas";

import type { UserRole } from "@/types/database";

export type AuthStatus =
  | "initializing"
  | "unauthenticated"
  | "loading_profile"
  | "authenticated"
  | "access_denied"
  | "error";

export interface LoginCredentials {
  email: string;
  password: string;
}

export interface AuthContextValue {
  status: AuthStatus;

  session: Session | null;
  user: User | null;

  userContext: CurrentUserContext | null;

  profile: UserProfile | null;
  preferences: UserPreferences | null;
  permissions: UserPermissions | null;
  role: UserRole | null;

  isAuthenticated: boolean;
  isLoading: boolean;

  isProjectManager: boolean;
  isTechnicalEvaluationTeam: boolean;

  error: string | null;

  signIn: (credentials: LoginCredentials) => Promise<void>;

  signOut: () => Promise<void>;

  refreshUserContext: () => Promise<void>;
}
