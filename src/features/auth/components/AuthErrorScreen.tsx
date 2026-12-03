
import { useState } from "react";

import {
  ShieldAlert,
  RefreshCw,
  LogOut,
  LoaderCircle,
} from "lucide-react";

import { toast } from "sonner";

import { useAuth } from "../hooks/useAuth";

import { getErrorMessage } from "@/lib/supabase/errors";

export function AuthErrorScreen() {
  const {
    status,
    error,
    signOut,
    refreshUserContext,
  } = useAuth();

  const [busy, setBusy] = useState(false);

  const accessDenied =
    status === "access_denied";

  async function handleSignOut() {
    setBusy(true);

    try {
      await signOut();
    } catch (cause) {
      toast.error(getErrorMessage(cause));
    } finally {
      setBusy(false);
    }
  }

  async function handleRetry() {
    setBusy(true);

    try {
      await refreshUserContext();
    } catch (cause) {
      toast.error(getErrorMessage(cause));
    } finally {
      setBusy(false);
    }
  }

  return (
    <main className="flex min-h-dvh items-center justify-center bg-slate-50 p-6">
      <section
        role="alert"
        className="w-full max-w-md rounded-2xl border border-slate-200 bg-white p-8 text-center shadow-sm"
      >
        <div className="mx-auto mb-6 flex h-16 w-16 items-center justify-center rounded-2xl bg-amber-50 text-amber-600">
          <ShieldAlert size={32} />
        </div>

        <h1 className="text-2xl font-semibold tracking-tight text-slate-900">
          {accessDenied
            ? "Application access denied"
            : "Unable to load your workspace"}
        </h1>

        <p className="mt-4 text-sm leading-6 text-slate-500">
          {error ??
            "Your application session could not be initialized."}
        </p>

        <div className="mt-8 space-y-3">
          {!accessDenied && (
            <button
              type="button"
              disabled={busy}
              onClick={handleRetry}
              className="flex h-11 w-full items-center justify-center gap-2 rounded-xl bg-blue-600 text-sm font-medium text-white disabled:opacity-60"
            >
              <RefreshCw size={17} />

              Retry
            </button>
          )}

          <button
            type="button"
            disabled={busy}
            onClick={handleSignOut}
            className="flex h-11 w-full items-center justify-center gap-2 rounded-xl border border-slate-200 text-sm font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-60"
          >
            {busy ? (
              <LoaderCircle
                size={17}
                className="animate-spin"
              />
            ) : (
              <LogOut size={17} />
            )}

            Return to sign in
          </button>
        </div>
      </section>
    </main>
  );
}
