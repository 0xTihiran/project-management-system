import { useState } from "react";
import { motion, MotionConfig } from "motion/react";
import {
  Bell,
  CheckCircle2,
  Database,
  Layers3,
  LayoutDashboard,
  Moon,
  Sun,
  Zap,
} from "lucide-react";

import { Button } from "@/components/ui/button";
import { Badge } from "@/components/ui/badge";
import { Card, CardContent } from "@/components/ui/card";
import { Toaster } from "@/components/ui/sonner";
import { toast } from "sonner";

const foundationCards = [
  {
    title: "Frontend",
    value: "Ready",
    description: "React + TypeScript + Vite",
    icon: LayoutDashboard,
    gradient: "from-blue-100 to-indigo-50 dark:from-blue-950 dark:to-slate-900",
    iconColor: "text-blue-600 dark:text-blue-400",
  },
  {
    title: "UI Components",
    value: "Ready",
    description: "Tailwind CSS + shadcn/ui",
    icon: Layers3,
    gradient: "from-violet-100 to-purple-50 dark:from-violet-950 dark:to-slate-900",
    iconColor: "text-violet-600 dark:text-violet-400",
  },
  {
    title: "Animation",
    value: "Ready",
    description: "Motion for React",
    icon: Zap,
    gradient: "from-emerald-100 to-teal-50 dark:from-emerald-950 dark:to-slate-900",
    iconColor: "text-emerald-600 dark:text-emerald-400",
  },
  {
    title: "Database",
    value: "Pending",
    description: "Supabase configuration in Phase 04",
    icon: Database,
    gradient: "from-amber-100 to-orange-50 dark:from-amber-950 dark:to-slate-900",
    iconColor: "text-amber-600 dark:text-amber-400",
  },
];

function App() {
  const [theme, setTheme] = useState<"light" | "dark">(() => {
    return document.documentElement.classList.contains("dark") ? "dark" : "light";
  });

  function toggleTheme() {
    const nextTheme = theme === "dark" ? "light" : "dark";

    document.documentElement.classList.toggle("dark", nextTheme === "dark");

    localStorage.setItem("pms-theme", nextTheme);
    setTheme(nextTheme);
  }

  function testNotification() {
    toast.success("Configuration successful", {
      description: "Notification system is working correctly.",
      duration: 4000,
    });
  }

  return (
    <MotionConfig reducedMotion="user">
      <div className="min-h-screen bg-slate-50 text-slate-900 transition-colors duration-300 dark:bg-[#090E1A] dark:text-slate-100">
        <header className="border-b border-slate-200 bg-white/80 backdrop-blur-xl dark:border-slate-800 dark:bg-slate-950/80">
          <div className="mx-auto flex max-w-7xl items-center justify-between gap-4 px-6 py-5">
            <div className="flex items-center gap-3">
              <div className="flex size-12 items-center justify-center rounded-2xl bg-gradient-to-br from-blue-500 to-indigo-600 text-white shadow-lg">
                <Layers3 size={26} />
              </div>

              <div>
                <h1 className="text-lg font-semibold tracking-tight">Project Management System</h1>

                <p className="text-xs text-slate-500 dark:text-slate-400">
                  Development environment · v4.1
                </p>
              </div>
            </div>

            <Button
              variant="outline"
              size="icon"
              onClick={toggleTheme}
              aria-label={theme === "dark" ? "Switch to light theme" : "Switch to dark theme"}
            >
              {theme === "dark" ? <Sun size={19} /> : <Moon size={19} />}
            </Button>
          </div>
        </header>

        <main className="mx-auto max-w-7xl space-y-8 px-6 py-10">
          <motion.section
            initial={{ opacity: 0, y: 15 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.4 }}
          >
            <Badge variant="secondary" className="mb-4">
              Phase 02 — Configuration
            </Badge>

            <h2 className="text-3xl font-bold tracking-tight">System foundation</h2>

            <p className="mt-2 text-slate-500 dark:text-slate-400">
              Application configuration and dependency verification.
            </p>
          </motion.section>

          <section className="grid grid-cols-1 gap-5 sm:grid-cols-2 xl:grid-cols-4">
            {foundationCards.map((item, index) => {
              const Icon = item.icon;

              return (
                <motion.div
                  key={item.title}
                  initial={{ opacity: 0, y: 20 }}
                  animate={{ opacity: 1, y: 0 }}
                  transition={{
                    duration: 0.4,
                    delay: index * 0.08,
                  }}
                  whileHover={{ y: -4 }}
                >
                  <Card
                    className={`h-full rounded-2xl border-white/50 bg-gradient-to-br shadow-sm dark:border-slate-800 ${item.gradient}`}
                  >
                    <CardContent className="space-y-4 p-6">
                      <div className="flex items-center justify-between">
                        <p className="text-sm font-medium text-slate-600 dark:text-slate-300">
                          {item.title}
                        </p>

                        <Icon size={23} className={item.iconColor} />
                      </div>

                      <h3 className="text-3xl font-bold">{item.value}</h3>

                      <p className="text-xs text-slate-500 dark:text-slate-400">
                        {item.description}
                      </p>
                    </CardContent>
                  </Card>
                </motion.div>
              );
            })}
          </section>

          <motion.section
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            transition={{ delay: 0.3, duration: 0.5 }}
          >
            <Card className="rounded-2xl border-slate-200 dark:border-slate-800 dark:bg-[#141E30]">
              <CardContent className="space-y-6 p-6">
                <div className="flex items-center justify-between">
                  <h3 className="font-semibold">Configuration progress</h3>

                  <span className="font-bold text-blue-600 dark:text-blue-400">100%</span>
                </div>

                <div
                  role="progressbar"
                  aria-label="Configuration preview progress"
                  aria-valuemin={0}
                  aria-valuemax={100}
                  aria-valuenow={100}
                  className="h-2.5 overflow-hidden rounded-full bg-slate-200 dark:bg-slate-800"
                >
                  <motion.div
                    initial={{ width: 0 }}
                    animate={{ width: "100%" }}
                    transition={{
                      duration: 1,
                      ease: "easeOut",
                    }}
                    className="h-full rounded-full bg-gradient-to-r from-blue-500 to-indigo-600"
                  />
                </div>

                <div className="flex items-center gap-2 text-sm text-emerald-600 dark:text-emerald-400">
                  <CheckCircle2 size={18} />

                  <span>Frontend foundation successfully configured.</span>
                </div>

                <Button onClick={testNotification} className="gap-2">
                  <Bell size={17} />
                  Test notification
                </Button>
              </CardContent>
            </Card>
          </motion.section>
        </main>

        <footer className="px-6 py-6 text-center text-xs text-slate-500">
          PMS v4.1 · Development Foundation
        </footer>

        <Toaster theme={theme} position="bottom-right" richColors closeButton />
      </div>
    </MotionConfig>
  );
}

export default App;
