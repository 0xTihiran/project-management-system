import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type PropsWithChildren,
} from "react";
import type { Session } from "@supabase/supabase-js";
import { supabase } from "@/lib/supabase/client";
import { queryClient } from "@/lib/query/query-client";
import { ApplicationError, normalizeDatabaseError } from "@/lib/supabase/errors";
import { getCurrentUserContext, signInWithPassword, signOutSession } from "../api/auth.api";
import type { CurrentUserContext } from "../schemas/auth.schemas";
import type { AuthContextValue, AuthStatus, LoginCredentials } from "../types/auth.types";
import { AuthContext } from "./auth-context";

export function AuthProvider({ children }: PropsWithChildren) {
  const [status, setStatus] = useState<AuthStatus>("initializing");
  const [session, setSession] = useState<Session | null>(null);
  const [userContext, setUserContext] = useState<CurrentUserContext | null>(null);
  const [error, setError] = useState<string | null>(null);
  const sessionRef = useRef<Session | null>(null);
  const requestVersionRef = useRef(0);
  const mountedRef = useRef(false);
  const authorizedUserIdRef = useRef<string | null>(null);

  const invalidatePendingRequests = useCallback(() => {
    requestVersionRef.current += 1;
  }, []);

  const resetApplicationCache = useCallback(() => {
    void queryClient.cancelQueries();
    queryClient.clear();
  }, []);

  const synchronizeSession = useCallback(async (nextSession: Session | null, forceRefresh = false): Promise<void> => {
    if (!mountedRef.current) return;
    const requestVersion = ++requestVersionRef.current;
    const previousUserId = sessionRef.current?.user.id ?? null;
    const nextUserId = nextSession?.user.id ?? null;
    sessionRef.current = nextSession;
    setSession(nextSession);
    if (previousUserId !== nextUserId || !nextSession) {
      resetApplicationCache();
      authorizedUserIdRef.current = null;
      setUserContext(null);
    }
    if (!nextSession) {
      setError(null);
      setStatus("unauthenticated");
      return;
    }
    if (!forceRefresh && authorizedUserIdRef.current === nextUserId) {
      setStatus("authenticated");
      return;
    }
    authorizedUserIdRef.current = null;
    setError(null);
    setStatus("loading_profile");
    try {
      const context = await getCurrentUserContext();
      if (!mountedRef.current || requestVersion !== requestVersionRef.current) return;
      if (context.user_id !== nextUserId || !context.profile.is_active || !context.has_application_access) {
        throw new ApplicationError("Your account is not authorized to access the PMS.", { kind: "authorization" });
      }
      authorizedUserIdRef.current = nextUserId;
      setUserContext(context);
      setStatus("authenticated");
    } catch (cause) {
      if (!mountedRef.current || requestVersion !== requestVersionRef.current) return;
      const applicationError = normalizeDatabaseError(cause);
      authorizedUserIdRef.current = null;
      resetApplicationCache();
      setUserContext(null);
      if (applicationError.kind === "authorization" || applicationError.kind === "authentication") {
        setError("Your account is not authorized to access the PMS. Contact your administrator if you require assistance.");
        setStatus("access_denied");
      } else {
        setError(applicationError.message);
        setStatus("error");
      }
    }
  }, [resetApplicationCache]);

  useEffect(() => {
    mountedRef.current = true;
    let active = true;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const { data: { subscription } } = supabase.auth.onAuthStateChange((event, nextSession) => {
      if (!active) return;
      if (timer !== undefined) clearTimeout(timer);
      invalidatePendingRequests();
      const previousUserId = sessionRef.current?.user.id ?? null;
      const nextUserId = nextSession?.user.id ?? null;
      if (previousUserId !== nextUserId || event === "SIGNED_OUT") {
        authorizedUserIdRef.current = null;
        resetApplicationCache();
        setUserContext(null);
        setStatus(nextSession ? "loading_profile" : "unauthenticated");
      }
      if (event === "TOKEN_REFRESHED" || event === "USER_UPDATED") {
        authorizedUserIdRef.current = null;
        if (nextSession) setStatus("loading_profile");
      }
      // Run RPCs outside the Supabase auth callback.
      timer = setTimeout(() => {
        timer = undefined;
        if (active) void synchronizeSession(nextSession);
      }, 0);
    });
    return () => {
      active = false;
      mountedRef.current = false;
      invalidatePendingRequests();
      authorizedUserIdRef.current = null;
      subscription.unsubscribe();
      if (timer !== undefined) clearTimeout(timer);
    };
  }, [synchronizeSession, resetApplicationCache, invalidatePendingRequests]);

  const signIn = useCallback(async (credentials: LoginCredentials): Promise<void> => {
    setError(null);
    await signInWithPassword(credentials);
  }, []);

  const signOut = useCallback(async (): Promise<void> => {
    await signOutSession();
    invalidatePendingRequests();
    sessionRef.current = null;
    authorizedUserIdRef.current = null;
    resetApplicationCache();
    setSession(null);
    setUserContext(null);
    setError(null);
    setStatus("unauthenticated");
  }, [resetApplicationCache, invalidatePendingRequests]);

  const refreshUserContext = useCallback(async (): Promise<void> => {
    await synchronizeSession(sessionRef.current, true);
  }, [synchronizeSession]);

  const value = useMemo<AuthContextValue>(() => {
    const isAuthenticated = status === "authenticated" && session !== null && userContext !== null && userContext.user_id === session.user.id;
    const authorizedContext = isAuthenticated ? userContext : null;
    const role = authorizedContext?.role ?? null;
    return {
      status, session, user: session?.user ?? null,
      userContext: authorizedContext,
      profile: authorizedContext?.profile ?? null,
      preferences: authorizedContext?.preferences ?? null,
      permissions: authorizedContext?.permissions ?? null,
      role, isAuthenticated,
      isLoading: status === "initializing" || status === "loading_profile",
      isProjectManager: role === "project_manager",
      isTechnicalEvaluationTeam: role === "technical_evaluation_team",
      error, signIn, signOut, refreshUserContext,
    };
  }, [status, session, userContext, error, signIn, signOut, refreshUserContext]);

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}
