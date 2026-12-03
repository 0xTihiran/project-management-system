
import { Link } from "react-router-dom";

import {
  ShieldAlert,
  ArrowLeft,
} from "lucide-react";

import { ROUTES } from "@/config/routes";

export function AccessDeniedPage() {
  return (
    <main className="flex min-h-[65dvh] items-center justify-center p-6">
      <section className="w-full max-w-md text-center">
        <div className="mx-auto mb-6 flex h-16 w-16 items-center justify-center rounded-2xl bg-amber-100 text-amber-600 dark:bg-amber-500/10 dark:text-amber-400">
          <ShieldAlert size={32} />
        </div>

        <h1 className="text-2xl font-semibold tracking-tight text-slate-900 dark:text-white">
          Access denied
        </h1>

        <p className="mt-3 text-sm leading-6 text-slate-500 dark:text-slate-400">
          You do not have the required permissions
          to access this resource.
        </p>

        <Link
          to={ROUTES.dashboard}
          replace
          className="mt-8 inline-flex items-center gap-2 rounded-xl bg-blue-600 px-5 py-3 text-sm font-medium text-white transition hover:bg-blue-700"
        >
          <ArrowLeft size={17} />
          Return to dashboard
        </Link>
      </section>
    </main>
  );
}
