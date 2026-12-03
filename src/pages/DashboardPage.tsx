import { useAuth } from "@/features/auth/hooks/useAuth";
export default function DashboardPage() {
  const { profile } = useAuth();
  return <section><h1 className="text-2xl font-semibold tracking-tight sm:text-3xl">Welcome, {profile?.full_name}</h1>{profile?.department && <p className="mt-2 text-sm text-slate-500 dark:text-slate-400">{profile.department}</p>}</section>;
}
