import { useEffect } from "react";
import { useAuth } from "@/features/auth/hooks/useAuth";
import { THEME_CONFIG, type ThemeMode } from "@/config/theme.config";

export function ThemeSync() {
  const { preferences } = useAuth();
  const theme = preferences?.theme;
  const reducedMotion = preferences?.reduced_motion;

  useEffect(() => {
    let saved: string | null = null;
    try { saved = localStorage.getItem(THEME_CONFIG.storageKey); } catch { /* Storage may be unavailable. */ }
    const mode: ThemeMode = theme ?? (saved === "light" || saved === "dark" || saved === "system" ? saved : THEME_CONFIG.defaultTheme);
    const media = window.matchMedia("(prefers-color-scheme: dark)");
    const apply = () => {
      document.documentElement.classList.toggle("dark", mode === "dark" || (mode === "system" && media.matches));
    };
    apply();
    if (theme) {
      try { localStorage.setItem(THEME_CONFIG.storageKey, theme); } catch { /* Database remains authoritative. */ }
    }
    media.addEventListener("change", apply);
    return () => media.removeEventListener("change", apply);
  }, [theme]);

  useEffect(() => {
    document.documentElement.dataset.reducedMotion = String(reducedMotion ?? false);
  }, [reducedMotion]);

  return null;
}
