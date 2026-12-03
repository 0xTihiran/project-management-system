import { lazy, Suspense } from "react";
import { BrowserRouter, Navigate, Route, Routes } from "react-router-dom";
import { ROUTES } from "@/config/routes";
import { RequireAuth } from "./RequireAuth";
import { PublicOnlyRoute } from "./PublicOnlyRoute";
import { AuthLoadingScreen } from "@/features/auth/components/AuthLoadingScreen";
import { NotFoundPage } from "@/pages/NotFoundPage";
import { RequirePermission } from "./RequirePermission";

const ProjectDetailsPage = lazy(() => import("@/pages/ProjectDetailsPage"));
const CreateProjectPage = lazy(() => import("@/pages/CreateProjectPage"));
const LoginPage = lazy(() => import("@/features/auth/pages/LoginPage"));
const DashboardPage = lazy(() => import("@/pages/DashboardPage"));
const ProjectsPage = lazy(() => import("@/pages/ProjectsPage"));
const AuditHistoryPage = lazy(() => import("@/pages/AuditHistoryPage"));
const ApplicationLayout = lazy(() => import("@/app/layouts/ApplicationLayout"));
const SettingsPage = lazy(() => import("@/pages/SettingsPage"));

export function AppRouter() {
  return (
    <BrowserRouter>
      <Suspense
        fallback={<AuthLoadingScreen message="Loading your workspace..." />}
      >
        <Routes>
          <Route element={<PublicOnlyRoute />}>
            <Route path={ROUTES.login} element={<LoginPage />} />
          </Route>

          <Route element={<RequireAuth />}>
            <Route element={<ApplicationLayout />}>
              <Route
                path={ROUTES.root}
                element={<Navigate to={ROUTES.dashboard} replace />}
              />

              <Route
                path={ROUTES.dashboard}
                element={<DashboardPage />}
              />

              <Route
                path={ROUTES.projects}
                element={<ProjectsPage />}
              />

              <Route
                element={
                  <RequirePermission permission="can_create_projects" />
                }
              >
                <Route
                  path={ROUTES.createProject}
                  element={<CreateProjectPage />}
                />
              </Route>

              <Route
                path={ROUTES.projectDetails}
                element={<ProjectDetailsPage />}
              />

              <Route
                path={ROUTES.auditHistory}
                element={<AuditHistoryPage />}
              />

              <Route
                path={ROUTES.settings}
                element={<SettingsPage />}
              />

              <Route path="*" element={<NotFoundPage />} />
            </Route>
          </Route>
        </Routes>
      </Suspense>
    </BrowserRouter>
  );
}