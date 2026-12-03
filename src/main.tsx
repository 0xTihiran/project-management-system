
import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

import App from "./App";

import "@/config/environment.config";

import { AppProviders } from "@/app/providers/AppProviders";

import { THEME_CONFIG } from "@/config/theme.config";

import "@/styles/globals.css";
import "./index.css";

const savedTheme = localStorage.getItem(
  THEME_CONFIG.storageKey,
);

const initialTheme =
  savedTheme === "light" ||
  savedTheme === "dark" ||
  savedTheme === "system"
    ? savedTheme
    : THEME_CONFIG.defaultTheme;

const prefersDark = window.matchMedia(
  "(prefers-color-scheme: dark)",
).matches;

const isDark =
  initialTheme === "dark" ||
  (initialTheme === "system" && prefersDark);

document.documentElement.classList.toggle(
  "dark",
  isDark,
);

const rootElement = document.getElementById("root");

if (!rootElement) {
  throw new Error(
    "Application root element was not found.",
  );
}

createRoot(rootElement).render(
  <StrictMode>
    <AppProviders>
      <App />
    </AppProviders>
  </StrictMode>,
);
