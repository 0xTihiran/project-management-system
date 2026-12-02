import { MotionConfig } from "motion/react";

import { Toaster } from "@/components/ui/sonner";

function App() {
  return (
    <MotionConfig reducedMotion="user">
      <main className="min-h-screen bg-[#F5F7FB] text-[#172033] dark:bg-[#090E1A] dark:text-slate-100">
        <div className="flex min-h-screen items-center justify-center p-6">
          <h1 className="text-center text-2xl font-semibold tracking-tight">
            Project Management System
          </h1>
        </div>
      </main>

      <Toaster position="bottom-right" richColors closeButton />
    </MotionConfig>
  );
}

export default App;
