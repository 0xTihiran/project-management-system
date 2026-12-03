import { lazy, Suspense } from "react";
import { BrowserRouter, Navigate, Route, Routes } from "react-router-dom";
import { ROUTES } from "@/config/routes";
import { RequireAuth } from "./RequireAuth";
import { PublicOnlyRoute } from "./PublicOnlyRoute";
import { AuthLoadingScreen } from "@/features/auth/components/AuthLoadingScreen";
import { NotFoundPage } from "@/pages/NotFoundPage";
const LoginPage = lazy(() => import("@/features/auth/pages/LoginPage"));
const DashboardPage = lazy(() => import("@/pages/DashboardPage"));
const ApplicationLayout = lazy(() => import("@/app/layouts/ApplicationLayout"));
export function AppRouter() {
  return <BrowserRouter><Suspense fallback={<AuthLoadingScreen message="Loading your workspace..." />}><Routes>
    <Route element={<PublicOnlyRoute />}><Route path={ROUTES.login} element={<LoginPage />} /></Route>
    <Route element={<RequireAuth />}><Route element={<ApplicationLayout />}>
      <Route path={ROUTES.root} element={<Navigate to={ROUTES.dashboard} replace />} />
      <Route path={ROUTES.dashboard} element={<DashboardPage />} />
      <Route path="*" element={<NotFoundPage />} />
    </Route></Route>
  </Routes></Suspense></BrowserRouter>;
}
