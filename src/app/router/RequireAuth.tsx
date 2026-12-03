
import {
  Navigate,
  Outlet,
  useLocation,
} from "react-router-dom";

import { ROUTES } from "@/config/routes";

import { useAuth } from "@/features/auth/hooks/useAuth";

import { AuthLoadingScreen } from "@/features/auth/components/AuthLoadingScreen";

import { AuthErrorScreen } from "@/features/auth/components/AuthErrorScreen";

export function RequireAuth() {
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

  if (!isAuthenticated) {
    return (
      <Navigate
        to={ROUTES.login}
        replace
        state={{
          from:
            location.pathname +
            location.search +
            location.hash,
        }}
      />
    );
  }

  return <Outlet />;
}
