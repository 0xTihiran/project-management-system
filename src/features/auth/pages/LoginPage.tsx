
import { useState } from "react";

import { useForm } from "react-hook-form";

import { zodResolver } from "@hookform/resolvers/zod";

import { motion, useReducedMotion } from "motion/react";

import {
  ArrowRight,
  Eye,
  EyeOff,
  Layers3,
  LoaderCircle,
  LockKeyhole,
  Mail,
  ShieldCheck,
  AlertCircle,
  Workflow,
  ChartNoAxesCombined,
  ClipboardCheck,
} from "lucide-react";

import { getErrorMessage } from "@/lib/supabase/errors";

import { useAuth } from "../hooks/useAuth";

import {
  loginSchema,
  type LoginFormValues,
} from "../schemas/auth.schemas";

const features = [
  {
    icon: Workflow,
    title: "Structured project management",
    description:
      "Organize projects, stages and nested activities.",
  },
  {
    icon: ChartNoAxesCombined,
    title: "Clear progress visibility",
    description:
      "Track planned schedules and actual delivery.",
  },
  {
    icon: ClipboardCheck,
    title: "Accountable project evaluation",
    description:
      "Maintain transparent records and Audit History.",
  },
];

export default function LoginPage() {
  const { signIn, isLoading } = useAuth();

  const reduceMotion = useReducedMotion();

  const [showPassword, setShowPassword] =
    useState(false);

  const [loginError, setLoginError] =
    useState<string | null>(null);

  const {
    register,
    handleSubmit,
    formState: {
      errors,
      isSubmitting,
    },
  } = useForm<LoginFormValues>({
    resolver: zodResolver(loginSchema),

    defaultValues: {
      email: "",
      password: "",
    },
  });

  const busy = isSubmitting || isLoading;

  async function onSubmit(
    values: LoginFormValues,
  ) {
    setLoginError(null);

    try {
      await signIn(values);
    } catch (error) {
      setLoginError(getErrorMessage(error));
    }
  }

  return (
    <main className="min-h-dvh bg-slate-50 lg:grid lg:grid-cols-[1.05fr_1fr]">
      <section className="relative hidden min-h-dvh overflow-hidden bg-linear-to-br from-slate-950 via-blue-950 to-indigo-950 p-12 text-white lg:flex lg:flex-col xl:p-16">

        <div
          aria-hidden="true"
          className="pointer-events-none absolute -right-40 -top-40 h-125 w-125 rounded-full bg-blue-500/15 blur-3xl"
        />

        <div
          aria-hidden="true"
          className="pointer-events-none absolute -bottom-32 -left-32 h-100 w-100 rounded-full bg-indigo-500/20 blur-3xl"
        />

        <div className="relative flex items-center gap-3">
          <div className="flex h-12 w-12 items-center justify-center rounded-2xl bg-linear-to-br from-blue-500 to-indigo-600 shadow-lg shadow-blue-950/40">
            <Layers3 size={25} />
          </div>

          <div>
            <div className="text-xl font-semibold tracking-tight">
              PMS
            </div>

            <div className="text-xs text-blue-200/70">
              Project Management System
            </div>
          </div>
        </div>

        <motion.div
          initial={
            reduceMotion
              ? false
              : { opacity: 0, y: 18 }
          }
          animate={{ opacity: 1, y: 0 }}
          transition={{
            duration: reduceMotion ? 0 : 0.5,
          }}
          className="relative my-auto max-w-xl py-16"
        >
          <div className="mb-5 text-xs font-semibold uppercase tracking-[0.22em] text-blue-300">
            Integrated project workspace
          </div>

          <h1 className="text-4xl font-semibold leading-tight tracking-tight xl:text-5xl">
            Plan with clarity.
            <span className="mt-2 block text-blue-300">
              Deliver with confidence.
            </span>
          </h1>

          <p className="mt-6 max-w-lg text-base leading-7 text-slate-300">
            A unified workspace for managing projects,
            tracking progress and evaluating delivery.
          </p>

          <div className="mt-12 space-y-6">
            {features.map(
              ({ icon: Icon, title, description }) => (
                <div
                  key={title}
                  className="flex items-start gap-4"
                >
                  <div className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl border border-white/10 bg-white/5 text-blue-300">
                    <Icon size={21} />
                  </div>

                  <div>
                    <h2 className="text-sm font-semibold">
                      {title}
                    </h2>

                    <p className="mt-1 text-sm leading-6 text-slate-400">
                      {description}
                    </p>
                  </div>
                </div>
              ),
            )}
          </div>
        </motion.div>

        <div className="relative flex items-center gap-2 text-sm text-slate-400">
          <ShieldCheck
            size={18}
            className="text-blue-300"
          />

          Secure, role-based application access
        </div>
      </section>

      <section className="flex min-h-dvh flex-col items-center justify-center px-6 py-12 sm:px-12">

        <motion.div
          initial={
            reduceMotion
              ? false
              : { opacity: 0, y: 12 }
          }
          animate={{ opacity: 1, y: 0 }}
          transition={{
            duration: reduceMotion ? 0 : 0.4,
          }}
          className="w-full max-w-md"
        >
          <div className="mb-10 flex items-center gap-3 lg:hidden">
            <div className="flex h-12 w-12 items-center justify-center rounded-2xl bg-blue-600 text-white">
              <Layers3 size={25} />
            </div>

            <div>
              <div className="text-xl font-semibold text-slate-900">
                PMS
              </div>

              <div className="text-xs text-slate-500">
                Project Management System
              </div>
            </div>
          </div>

          <header className="mb-9">
            <h1 className="text-3xl font-semibold tracking-tight text-slate-900 sm:text-4xl">
              Welcome back
            </h1>

            <p className="mt-3 text-sm leading-6 text-slate-500">
              Sign in to access your project management
              workspace.
            </p>
          </header>

          {loginError && (
            <div
              role="alert"
              className="mb-6 flex items-start gap-3 rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700"
            >
              <AlertCircle
                size={18}
                className="mt-0.5 shrink-0"
              />

              <span>{loginError}</span>
            </div>
          )}

          <form
            onSubmit={handleSubmit(onSubmit)}
            className="space-y-6"
            noValidate
          >
            <div>
              <label
                htmlFor="email"
                className="mb-2 block text-sm font-medium text-slate-700"
              >
                Email address
              </label>

              <div className="relative">
                <Mail
                  size={19}
                  aria-hidden="true"
                  className="pointer-events-none absolute left-4 top-1/2 -translate-y-1/2 text-slate-400"
                />

                <input
                  id="email"
                  type="email"
                  autoComplete="username"
                  placeholder="name@example.com"
                  disabled={busy}
                  aria-invalid={Boolean(errors.email)}
                  aria-describedby={
                    errors.email
                      ? "email-error"
                      : undefined
                  }
                  {...register("email")}
                  className="h-13 w-full rounded-xl border border-slate-300 bg-white pl-12 pr-4 text-sm text-slate-900 outline-none transition focus:border-blue-500 focus:ring-4 focus:ring-blue-500/10 disabled:opacity-60"
                />
              </div>

              {errors.email && (
                <p
                  id="email-error"
                  className="mt-2 text-xs text-red-600"
                >
                  {errors.email.message}
                </p>
              )}
            </div>

            <div>
              <label
                htmlFor="password"
                className="mb-2 block text-sm font-medium text-slate-700"
              >
                Password
              </label>

              <div className="relative">
                <LockKeyhole
                  size={19}
                  aria-hidden="true"
                  className="pointer-events-none absolute left-4 top-1/2 -translate-y-1/2 text-slate-400"
                />

                <input
                  id="password"
                  type={
                    showPassword
                      ? "text"
                      : "password"
                  }
                  autoComplete="current-password"
                  placeholder="Enter your password"
                  disabled={busy}
                  aria-invalid={
                    Boolean(errors.password)
                  }
                  aria-describedby={
                    errors.password
                      ? "password-error"
                      : undefined
                  }
                  {...register("password")}
                  className="h-13 w-full rounded-xl border border-slate-300 bg-white pl-12 pr-12 text-sm text-slate-900 outline-none transition focus:border-blue-500 focus:ring-4 focus:ring-blue-500/10 disabled:opacity-60"
                />

                <button
                  type="button"
                  onClick={() =>
                    setShowPassword(
                      (previous) => !previous,
                    )
                  }
                  aria-label={
                    showPassword
                      ? "Hide password"
                      : "Show password"
                  }
                  aria-pressed={showPassword}
                  className="absolute right-3 top-1/2 flex h-8 w-8 -translate-y-1/2 items-center justify-center rounded-md text-slate-400 hover:bg-slate-100 hover:text-slate-700"
                >
                  {showPassword ? (
                    <EyeOff size={19} />
                  ) : (
                    <Eye size={19} />
                  )}
                </button>
              </div>

              {errors.password && (
                <p
                  id="password-error"
                  className="mt-2 text-xs text-red-600"
                >
                  {errors.password.message}
                </p>
              )}
            </div>

            <button
              type="submit"
              disabled={busy}
              className="flex h-13 w-full items-center justify-center gap-2 rounded-xl bg-linear-to-r from-blue-600 to-indigo-600 text-sm font-semibold text-white shadow-lg shadow-blue-600/15 transition hover:brightness-110 disabled:cursor-not-allowed disabled:opacity-60"
            >
              {busy ? (
                <>
                  <LoaderCircle
                    size={18}
                    className="animate-spin"
                  />

                  Signing in...
                </>
              ) : (
                <>
                  Sign in

                  <ArrowRight size={18} />
                </>
              )}
            </button>
          </form>

          <div className="mt-9 border-t border-slate-200 pt-6">
            <div className="flex items-center justify-center gap-2 text-xs text-slate-500">
              <ShieldCheck size={16} />

              Authorized personnel only
            </div>

            <p className="mt-3 text-center text-xs leading-5 text-slate-400">
              Contact your system administrator for
              account assistance.
            </p>
          </div>
        </motion.div>
      </section>
    </main>
  );
}
