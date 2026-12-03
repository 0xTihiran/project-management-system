import { createClient } from "@supabase/supabase-js";
import { useQueryClient } from "@tanstack/react-query";
import { UserRound, Palette, LayoutGrid, Bell, ShieldCheck } from "lucide-react";
import { useState, type FormEvent } from "react";
import { supabase } from "@/lib/supabase/client";
import { getErrorMessage } from "@/lib/supabase/errors";
import { toast } from "sonner";
import { useAuth } from "@/features/auth/hooks/useAuth";

function ProfileEditor({ name, phone, revision }: { name: string; phone: string | null; revision: string }) {
  const { refreshUserContext } = useAuth();
  const [fullName, setFullName] = useState(name);
  const [phoneNumber, setPhoneNumber] = useState(phone ?? "");
  const [busy, setBusy] = useState(false);
  const [errorMessage, setErrorMessage] = useState("");
  const [saved, setSaved] = useState(false);
  const changed = fullName.trim() !== name || (phoneNumber.trim() || null) !== phone;
  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy || saved || !changed || !fullName.trim()) return;
    setBusy(true);
    setErrorMessage("");
    try {
      const { error } = await supabase.rpc("update_my_profile", {
        p_changes: { full_name: fullName.trim(), phone: phoneNumber.trim() || null },
        p_expected_updated_at: revision,
      });
      if (error) throw error;
      setSaved(true);
      toast.success("Profile saved.");
      await refreshUserContext();
    } catch (error) {
      setErrorMessage(getErrorMessage(error));
    } finally { setBusy(false); }
  }
  return <form onSubmit={save} className="mt-5 space-y-4 border-t border-border pt-5">
    <label className="block space-y-1 text-sm font-medium">Full name
      <input className="block w-full rounded-lg border border-border bg-background px-3 py-2" value={fullName} onChange={e => setFullName(e.target.value)} required maxLength={250} disabled={busy || saved} />
    </label>
    <label className="block space-y-1 text-sm font-medium">Phone number
      <input className="block w-full rounded-lg border border-border bg-background px-3 py-2" type="tel" autoComplete="tel" value={phoneNumber} onChange={e => setPhoneNumber(e.target.value)} maxLength={50} disabled={busy || saved} />
    </label>
    <p className="text-xs text-muted-foreground">Only your name and phone number can be changed. Clear the phone field to remove it.</p>
    {errorMessage && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{errorMessage}</p>}
    <div className="flex flex-wrap gap-2">
      <button type="submit" disabled={busy || saved || !changed || !fullName.trim()} className="rounded-lg bg-blue-600 px-4 py-2 text-sm font-medium text-white disabled:opacity-50">{busy ? "Saving…" : "Save profile"}</button>
      <button type="button" disabled={busy || saved || !changed} onClick={() => { setFullName(name); setPhoneNumber(phone ?? ""); setErrorMessage(""); }} className="rounded-lg border border-border px-4 py-2 text-sm disabled:opacity-50">Discard changes</button>
      {(errorMessage || saved) && <button type="button" disabled={busy} onClick={() => void refreshUserContext()} className="rounded-lg border border-border px-4 py-2 text-sm">Refresh profile</button>}
    </div>
  </form>;
}

type WorkspacePreferences = {
  theme: "light" | "dark" | "system";
  reduced_motion: boolean;
  project_view: "grid" | "list";
  sidebar_collapsed: boolean;
  page_size: number;
};

function PreferenceEditor({ initial, appearance }: { initial: WorkspacePreferences; appearance: boolean }) {
  const { refreshUserContext } = useAuth();
  const [draft, setDraft] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [saved, setSaved] = useState(false);
  const changes = appearance ? {
    ...(draft.theme !== initial.theme ? { theme: draft.theme } : {}),
    ...(draft.reduced_motion !== initial.reduced_motion ? { reduced_motion: draft.reduced_motion } : {}),
  } : {
    ...(draft.project_view !== initial.project_view ? { project_view: draft.project_view } : {}),
    ...(draft.sidebar_collapsed !== initial.sidebar_collapsed ? { sidebar_collapsed: draft.sidebar_collapsed } : {}),
    ...(draft.page_size !== initial.page_size ? { page_size: draft.page_size } : {}),
  };
  const changed = Object.keys(changes).length > 0;
  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!changed || busy || saved) return;
    setBusy(true);
    setMessage("");
    try {
      const { error } = await supabase.rpc("update_my_preferences", { p_changes: changes });
      if (error) throw error;
      setSaved(true);
      toast.success("Preferences saved.");
      await refreshUserContext();
    } catch (error) { setMessage(getErrorMessage(error)); }
    finally { setBusy(false); }
  }
  const selectClass = "block w-full rounded-lg border border-border bg-background px-3 py-2";
  return <form onSubmit={save} className="space-y-4">
    <fieldset disabled={busy || saved} className="space-y-4 disabled:opacity-60">
      {appearance ? <>
        <label className="block space-y-1 text-sm font-medium">Application theme
          <select className={selectClass} value={draft.theme} onChange={e => setDraft(d => ({ ...d, theme: e.target.value as WorkspacePreferences["theme"] }))}>
            <option value="light">Light</option><option value="dark">Dark</option><option value="system">System</option>
          </select>
        </label>
        <label className="flex items-center gap-3 text-sm"><input type="checkbox" checked={draft.reduced_motion} onChange={e => setDraft(d => ({ ...d, reduced_motion: e.target.checked }))} /> Reduce animations and transitions</label>
      </> : <>
        <label className="block space-y-1 text-sm font-medium">Default project view
          <select className={selectClass} value={draft.project_view} onChange={e => setDraft(d => ({ ...d, project_view: e.target.value as WorkspacePreferences["project_view"] }))}><option value="grid">Grid</option><option value="list">List</option></select>
        </label>
        <label className="flex items-center gap-3 text-sm"><input type="checkbox" checked={draft.sidebar_collapsed} onChange={e => setDraft(d => ({ ...d, sidebar_collapsed: e.target.checked }))} /> Collapse desktop sidebar</label>
        <label className="block space-y-1 text-sm font-medium">Default records per page
          <select className={selectClass} value={draft.page_size} onChange={e => setDraft(d => ({ ...d, page_size: Number(e.target.value) }))}>{[12, 24, 48].map(size => <option key={size} value={size}>{size}</option>)}</select>
        </label>
        <p className="text-xs text-muted-foreground">Project listing defaults apply when you reopen the Projects page.</p>
      </>}
    </fieldset>
    {message && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{message}</p>}
    <div className="flex flex-wrap gap-2">
      <button type="submit" disabled={!changed || busy || saved} className="rounded-lg bg-blue-600 px-4 py-2 text-sm font-medium text-white disabled:opacity-50">{busy ? "Saving…" : "Save preferences"}</button>
      <button type="button" disabled={!changed || busy || saved} onClick={() => { setDraft(initial); setMessage(""); }} className="rounded-lg border border-border px-4 py-2 text-sm disabled:opacity-50">Discard changes</button>
      {(saved || message) && <button type="button" disabled={busy} onClick={() => void refreshUserContext()} className="rounded-lg border border-border px-4 py-2 text-sm">Refresh preferences</button>}
    </div>
  </form>;
}

function NotificationEditor({ initial, userId }: { initial: boolean; userId: string }) {
  const { refreshUserContext } = useAuth();
  const cache = useQueryClient();
  const [enabled, setEnabled] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [saved, setSaved] = useState(false);
  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy || saved || enabled === initial) return;
    setBusy(true);
    setMessage("");
    try {
      const { error } = await supabase.rpc("update_deadline_notification_preference", { p_enabled: enabled });
      if (error) throw error;
      setSaved(true);
      await cache.invalidateQueries({ queryKey: ["deadline-preference", userId] });
      await cache.invalidateQueries({ queryKey: ["deadline-notifications", userId] });
      await refreshUserContext();
      toast.success("Notification preference saved.");
    } catch (error) { setMessage(getErrorMessage(error)); }
    finally { setBusy(false); }
  }
  return <form onSubmit={save} className="space-y-4">
    <label className="flex items-center gap-3 text-sm font-medium"><input type="checkbox" checked={enabled} disabled={busy || saved} onChange={e => setEnabled(e.target.checked)} /> Enable deadline popups</label>
    <p className="text-sm text-muted-foreground">Receive reminders for authorized main projects that are due soon, due today or overdue. This does not change project reminder schedules or other users' preferences.</p>
    {message && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{message}</p>}
    <div className="flex flex-wrap gap-2">
      <button type="submit" disabled={busy || saved || enabled === initial} className="rounded-lg bg-blue-600 px-4 py-2 text-sm font-medium text-white disabled:opacity-50">{busy ? "Saving…" : "Save preference"}</button>
      <button type="button" disabled={busy || saved || enabled === initial} onClick={() => { setEnabled(initial); setMessage(""); }} className="rounded-lg border border-border px-4 py-2 text-sm disabled:opacity-50">Discard changes</button>
      {(saved || message) && <button type="button" disabled={busy} onClick={() => void refreshUserContext()} className="rounded-lg border border-border px-4 py-2 text-sm">Refresh preference</button>}
    </div>
  </form>;
}

function PasswordEditor({ email, userId }: { email: string | null; userId: string }) {
  const [current, setCurrent] = useState("");
  const [password, setPassword] = useState("");
  const [confirmation, setConfirmation] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [success, setSuccess] = useState(false);
  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy || !email) return;
    setMessage("");
    setSuccess(false);
    if (!current || password.length < 12 || password !== confirmation || password === current) {
      setMessage("Enter your current password and a different new password of at least 12 characters, with matching confirmation.");
      return;
    }
    setBusy(true);
    try {
      // A separate, non-persistent session prevents verification from replacing the application session.
      const verifier = createClient(import.meta.env.VITE_SUPABASE_URL, import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY, {
        auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false, storageKey: "pms-password-verification" },
      });
      try {
        const { data, error } = await verifier.auth.signInWithPassword({ email, password: current });
        if (error || !data.session || data.user?.id !== userId) {
          setMessage("Current password verification failed. Check your password or try again later.");
          return;
        }
        const { data: active, error: activeError } = await supabase.auth.getSession();
        if (activeError || active.session?.user.id !== userId) {
          setMessage("Your application session changed. Sign in again before changing your password.");
          return;
        }
        const { error: updateError } = await verifier.auth.updateUser({ password });
        if (updateError) {
          setMessage("Password change was rejected. Check the password requirements or try again later.");
          return;
        }
        setSuccess(true);
        toast.success("Password changed successfully.");
      } finally {
        await verifier.auth.signOut({ scope: "local" }).catch(() => undefined);
      }
    } catch {
      setMessage("Unable to complete the password change. If the request was interrupted, verify your password before retrying.");
    } finally {
      setCurrent(""); setPassword(""); setConfirmation(""); setBusy(false);
    }
  }
  const inputClass = "block w-full rounded-lg border border-border bg-background px-3 py-2";
  return <form onSubmit={save} className="mt-5 space-y-4 border-t border-border pt-5">
    <h3 className="font-semibold">Change password</h3>
    <p className="text-sm text-muted-foreground">Use at least 12 characters and a unique password. Your current password is required.</p>
    <fieldset disabled={busy || !email} className="space-y-3 disabled:opacity-60">
      <label className="block space-y-1 text-sm font-medium">Current password<input className={inputClass} type="password" autoComplete="current-password" required value={current} onChange={e => setCurrent(e.target.value)} /></label>
      <label className="block space-y-1 text-sm font-medium">New password<input className={inputClass} type="password" autoComplete="new-password" minLength={12} required value={password} onChange={e => setPassword(e.target.value)} /></label>
      <label className="block space-y-1 text-sm font-medium">Confirm new password<input className={inputClass} type="password" autoComplete="new-password" minLength={12} required value={confirmation} onChange={e => setConfirmation(e.target.value)} /></label>
    </fieldset>
    {!email && <p role="alert" className="text-sm">Password changes require an email-based account.</p>}
    {message && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{message}</p>}
    {success && <p role="status" className="text-sm">Password changed. Use your new password the next time you sign in.</p>}
    <button type="submit" disabled={busy || !email || !current || !password || !confirmation} className="rounded-lg bg-blue-600 px-4 py-2 text-sm font-medium text-white disabled:opacity-50">{busy ? "Changing password…" : "Change password"}</button>
  </form>;
}

export default function SettingsPage() {
  const { profile, preferences, isProjectManager } = useAuth();
  if (!profile || !preferences) return <p role="status">Loading account settings…</p>;
  const sections = [
    { title: "My profile", icon: UserRound, values: [["Full name", profile.full_name], ["Email", profile.email], ["Phone", profile.phone], ["Role", isProjectManager ? "Project Manager" : "Technical Evaluation Team"], ["Department", profile.department], ["Designation", profile.designation]] },
    { title: "Appearance", icon: Palette, values: [["Theme", preferences.theme], ["Reduced motion", preferences.reduced_motion ? "Enabled" : "Disabled"]] },
    { title: "Workspace preferences", icon: LayoutGrid, values: [["Project view", preferences.project_view], ["Sidebar", preferences.sidebar_collapsed ? "Collapsed" : "Expanded"], ["Records per page", String(preferences.page_size)]] },
    { title: "Notifications", icon: Bell, values: [["Deadline popups", preferences.deadline_popups_enabled ? "Enabled" : "Disabled"]] },
    { title: "Account security", icon: ShieldCheck, values: [["Account status", profile.is_active ? "Active" : "Inactive"]] },
  ];
  return <div className="space-y-6">
    <header><h1 className="text-3xl font-bold tracking-tight">Settings</h1><p className="mt-2 text-sm text-muted-foreground">Your account information and workspace preferences.</p></header>
    <div className="grid gap-5 xl:grid-cols-2">
      {sections.map(({ title, icon: Icon, values }) => <section key={title} className="rounded-2xl border border-border bg-card p-6 shadow-sm">
        <h2 className="mb-5 flex items-center gap-3 text-lg font-semibold"><Icon size={22} className="text-blue-500" />{title}</h2>
        {title !== "Appearance" && title !== "Workspace preferences" && title !== "Notifications" && <dl className="space-y-3">{values.map(([label, value]) => <div key={label} className="flex flex-wrap justify-between gap-2 border-b border-border pb-3 last:border-0"><dt className="text-sm text-muted-foreground">{label}</dt><dd className="break-all text-sm font-medium">{value || "Not specified"}</dd></div>)}</dl>}
        {(title === "Appearance" || title === "Workspace preferences") && <PreferenceEditor key={`${profile.id}:${title}:${title === "Appearance" ? `${preferences.theme}:${preferences.reduced_motion}` : `${preferences.project_view}:${preferences.sidebar_collapsed}:${preferences.page_size}`}`} initial={preferences} appearance={title === "Appearance"} />}
        {title === "Notifications" && <NotificationEditor key={`${profile.id}:${preferences.deadline_popups_enabled}`} initial={preferences.deadline_popups_enabled} userId={profile.id} />}
        {title === "Account security" && <PasswordEditor key={profile.id} email={profile.email} userId={profile.id} />}
        {title === "My profile" && <ProfileEditor key={`${profile.id}:${profile.updated_at}`} name={profile.full_name} phone={profile.phone} revision={profile.updated_at} />}
      </section>)}
    </div>
  </div>;
}
