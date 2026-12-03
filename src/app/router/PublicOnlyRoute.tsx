
import {
  Navigate,
  Outlet,
  useLocation,
} from "react-router-dom";

import { ROUTES } from "@/config/routes";

import { useAuth } from "@/features/auth/hooks/useAuth";

import { AuthLoadingScreen } from "@/features/auth/components/AuthLoadingScreen";

import { AuthErrorScreen } from "@/features/auth/components/AuthErrorScreen";

function resolveRedirect(
  state: unknown,
): string {
  if (
    typeof state !== "object" ||
    state === null ||
    !("from" in state)
  ) {
    return ROUTES.dashboard;
  }

  const destination = state.from;

  if (
    typeof destination !== "string" ||
    !destination.startsWith("/") ||
    destination.startsWith("//") ||
    destination.includes("\\") ||
    Array.from(destination).some((character) => {
  const code = character.charCodeAt(0);
  return code <= 31 || code === 127;
})
  ) {
    return ROUTES.dashboard;
  }

  const url = new URL(
    destination,
    window.location.origin,
  );

  if (
    url.origin !== window.location.origin ||
    url.pathname === ROUTES.login ||
    url.pathname === `${ROUTES.login}/`
  ) {
    return ROUTES.dashboard;
  }

  return (
    url.pathname +
    url.search +
    url.hash
  );
}

export function PublicOnlyRoute() {
  const {
    status,
    isLoading,
    isAuthenticated,
  } = useAuth();

  const location = useLocation();

  if (isLoading) {
    return <AuthLoadingScreen />;
  }

  if (
    status === "access_denied" ||
    status === "error"
  ) {
    return <AuthErrorScreen />;
  }

  if (isAuthenticated) {
    return (
      <Navigate
        to={resolveRedirect(location.state)}
        replace
      />
    );
  }

  return <Outlet />;
}
