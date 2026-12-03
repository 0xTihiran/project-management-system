
import {
  Layers3,
  LoaderCircle,
} from "lucide-react";

interface AuthLoadingScreenProps {
  message?: string;
}

export function AuthLoadingScreen({
  message = "Preparing your workspace...",
}: AuthLoadingScreenProps) {
  return (
    <main
      role="status"
      aria-live="polite"
      className="flex min-h-dvh items-center justify-center bg-slate-50 px-6"
    >
      <div className="flex flex-col items-center text-center">
        <div className="mb-6 flex h-16 w-16 items-center justify-center rounded-2xl bg-linear-to-br from-blue-600 to-indigo-600 text-white shadow-xl shadow-blue-600/20">
          <Layers3 size={32} />
        </div>

        <h1 className="text-xl font-semibold tracking-tight text-slate-900">
          Project Management System
        </h1>

        <div className="mt-5 flex items-center gap-3 text-sm text-slate-500">
          <LoaderCircle
            size={19}
            className="animate-spin text-blue-600"
          />

          {message}
        </div>
      </div>
    </main>
  );
}
