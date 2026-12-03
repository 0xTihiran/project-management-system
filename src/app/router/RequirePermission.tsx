
import { Outlet } from "react-router-dom";

import { useAuth } from "@/features/auth/hooks/useAuth";

import type { UserPermissions } from "@/features/auth/schemas/auth.schemas";

import { AccessDeniedPage } from "@/pages/AccessDeniedPage";

type GrantedPermission = Exclude<
  keyof UserPermissions,
  "is_project_read_only"
>;

interface RequirePermissionProps {
  permission: GrantedPermission;
}

export function RequirePermission({
  permission,
}: RequirePermissionProps) {
  const {
    isAuthenticated,
    permissions,
  } = useAuth();

  if (
    !isAuthenticated ||
    permissions?.[permission] !== true
  ) {
    return <AccessDeniedPage />;
  }

  return <Outlet />;
}
