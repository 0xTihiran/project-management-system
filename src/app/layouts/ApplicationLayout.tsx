
import { useState } from "react";
import { NavLink, Outlet, useLocation } from "react-router-dom";
import {
  Layers3,
  LayoutDashboard,
  FolderKanban,
  PanelLeftClose,
  PanelLeftOpen,
  Menu,
  X,
  LogOut,
  LoaderCircle,
  History as HistoryIcon,
  Settings as SettingsIcon,
} from "lucide-react";
import { toast } from "sonner";
import { useAuth } from "@/features/auth/hooks/useAuth";
import { supabase } from "@/lib/supabase/client";
import { getErrorMessage } from "@/lib/supabase/errors";
import type { ThemeMode } from "@/config/theme.config";
import { ROUTES } from "@/config/routes";
import DeadlineNotifications from "@/features/notifications/DeadlineNotifications";

const navigation = [
  {
    label: "Dashboard",
    path: ROUTES.dashboard,
    icon: LayoutDashboard,
  },
  {
    label: "Projects",
    path: ROUTES.projects,
    icon: FolderKanban,
  },
  {
    label: "Audit History",
    path: ROUTES.auditHistory,
    icon: HistoryIcon,
  },
  {
    label: "Settings",
    path: ROUTES.settings,
    icon: SettingsIcon,
  },
];

export default function ApplicationLayout() {
  const {
    profile,
    preferences,
    isProjectManager,
    signOut,
    refreshUserContext,
  } = useAuth();

  const [mobileOpen, setMobileOpen] = useState(false);
  const [saving, setSaving] = useState(false);
  const [signingOut, setSigningOut] = useState(false);

  const location = useLocation();
  const collapsed = preferences?.sidebar_collapsed ?? false;

  const title =
    navigation.find((item) => item.path === location.pathname)?.label ??
    "Workspace";

  async function changeTheme(theme: ThemeMode) {
    setSaving(true);

    try {
      const { error } = await supabase.rpc("update_my_preferences", {
        p_changes: { theme },
      });

      if (error) throw error;

      await refreshUserContext();
    } catch (error) {
      toast.error(getErrorMessage(error));
    } finally {
      setSaving(false);
    }
  }

  async function toggleSidebar() {
    setSaving(true);

    try {
      const { error } = await supabase.rpc("update_my_preferences", {
        p_changes: { sidebar_collapsed: !collapsed },
      });

      if (error) throw error;

      await refreshUserContext();
    } catch (error) {
      toast.error(getErrorMessage(error));
    } finally {
      setSaving(false);
    }
  }

  async function handleSignOut() {
    setSigningOut(true);

    try {
      await signOut();
    } catch (error) {
      toast.error(getErrorMessage(error));
    } finally {
      setSigningOut(false);
    }
  }

  function renderNavigation(compact: boolean) {
    return (
      <nav aria-label="Main navigation" className="flex-1 space-y-1 p-3">
        {navigation.map(({ label, path, icon: Icon }) => (
          <NavLink
            key={path}
            to={path}
            end
            onClick={() => setMobileOpen(false)}
            title={compact ? label : undefined}
            aria-label={label}
            className={({ isActive }) =>
              `flex items-center gap-3 rounded-xl px-3 py-3 text-sm font-medium transition-colors ${
                compact ? "justify-center" : ""
              } ${
                isActive
                  ? "bg-blue-600 text-white"
                  : "text-slate-300 hover:bg-slate-800 hover:text-white"
              }`
            }
          >
            <Icon size={20} className="shrink-0" />
            {!compact && <span>{label}</span>}
          </NavLink>
        ))}
      </nav>
    );
  }

  return (
    <div className="flex min-h-dvh pms-theme-surface bg-background text-foreground">
      <aside
        className={`sticky top-0 hidden h-dvh shrink-0 flex-col transition-[width] duration-250 bg-sidebar text-sidebar-foreground md:flex ${
          collapsed ? "w-20" : "w-64"
        }`}
      >
        <div
          className={`flex h-16 items-center gap-3 border-b border-white/10 px-5 ${
            collapsed ? "justify-center" : ""
          }`}
        >
          <Layers3 size={27} className="shrink-0 text-blue-400" />
          {!collapsed && <span className="font-semibold">PMS</span>}
        </div>

        {renderNavigation(collapsed)}

        <button
          type="button"
          disabled={saving}
          onClick={toggleSidebar}
          aria-label={collapsed ? "Expand sidebar" : "Collapse sidebar"}
          className="m-3 flex items-center justify-center gap-3 rounded-xl border border-white/10 p-3 text-sm text-slate-300 hover:bg-white/10 disabled:opacity-50"
        >
          {collapsed ? (
            <PanelLeftOpen size={20} />
          ) : (
            <>
              <PanelLeftClose size={20} />
              Collapse sidebar
            </>
          )}
        </button>
      </aside>

      {mobileOpen && (
        <div className="fixed inset-0 z-50 md:hidden">
          <button
            type="button"
            aria-label="Close navigation"
            onClick={() => setMobileOpen(false)}
            className="absolute inset-0 bg-black/60"
          />

          <aside className="relative flex h-full w-72 max-w-[85vw] flex-col bg-sidebar text-sidebar-foreground">
            <div className="flex h-16 items-center justify-between border-b border-white/10 px-5">
              <span className="flex items-center gap-3 font-semibold">
                <Layers3 className="text-blue-400" />
                PMS
              </span>

              <button
                type="button"
                aria-label="Close navigation"
                onClick={() => setMobileOpen(false)}
              >
                <X size={22} />
              </button>
            </div>

            {renderNavigation(false)}
          </aside>
        </div>
      )}

      <div className="min-w-0 flex-1">
        <header className="sticky top-0 z-20 flex min-h-16 items-center justify-between gap-3 border-b pms-theme-surface border-border bg-card px-4 sm:px-6">
          <div className="flex min-w-0 items-center gap-3">
            <button
              type="button"
              aria-label="Open navigation"
              onClick={() => setMobileOpen(true)}
              className="rounded-lg p-2 hover:bg-slate-100 dark:hover:bg-slate-800 md:hidden"
            >
              <Menu size={22} />
            </button>

            <span className="truncate font-semibold">{title}</span>
          </div>

          <div className="flex items-center gap-3">
            <select
              aria-label="Color theme"
              value={preferences?.theme ?? "system"}
              disabled={saving || signingOut}
              onChange={(event) => {
                const mode = event.target.value;

                if (
                  mode === "light" ||
                  mode === "dark" ||
                  mode === "system"
                ) {
                  void changeTheme(mode);
                }
              }}
              className="rounded-lg border border-input bg-card px-2 py-2 text-sm text-foreground disabled:opacity-50"
            >
              <option value="light">Light</option>
              <option value="dark">Dark</option>
              <option value="system">System</option>
            </select>

            <div className="hidden text-right sm:block">
              <p className="text-sm font-semibold">
                {profile?.full_name}
              </p>

              <p className="text-xs text-slate-500 dark:text-slate-400">
                {isProjectManager
                  ? "Project Manager"
                  : "Technical Evaluation Team"}
              </p>
            </div>

            <button
              type="button"
              onClick={handleSignOut}
              disabled={signingOut}
              aria-label="Sign out"
              className="flex items-center gap-2 rounded-lg border border-slate-200 p-2.5 text-sm hover:bg-slate-100 disabled:opacity-50 dark:border-slate-700 dark:hover:bg-slate-800"
            >
              {signingOut ? (
                <LoaderCircle size={18} className="animate-spin" />
              ) : (
                <LogOut size={18} />
              )}

              <span className="hidden sm:inline">Sign out</span>
            </button>
          </div>
        </header>

        <main className="mx-auto w-full max-w-[1600px] p-4 sm:p-6 lg:p-8">
          <Outlet />
        </main>

        <DeadlineNotifications key={profile?.id} />
      </div>
    </div>
  );
}
