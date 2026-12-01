import { Monitor, Moon, Sun } from "lucide-react";
import { useEffect, useSyncExternalStore } from "react";

import { Button } from "@/components/ui/button";
import {
  nextTheme,
  parseTheme,
  resolveTheme,
  THEME_COLORS,
  THEME_STORAGE_KEY,
  type Theme,
} from "@/lib/theme";

const ICONS = { light: Sun, dark: Moon, system: Monitor } satisfies Record<Theme, unknown>;
const CHANGE_EVENT = "themechange";

function readStoredTheme(): Theme {
  try {
    return parseTheme(localStorage.getItem(THEME_STORAGE_KEY));
  } catch {
    return "system";
  }
}

function storeTheme(theme: Theme) {
  try {
    localStorage.setItem(THEME_STORAGE_KEY, theme);
  } catch {
    // Storage can be unavailable (private mode); the theme still applies for this page.
  }
  dispatchEvent(new Event(CHANGE_EVENT));
}

// Other tabs report through `storage`; this tab through CHANGE_EVENT.
function subscribe(onChange: () => void) {
  addEventListener("storage", onChange);
  addEventListener(CHANGE_EVENT, onChange);
  return () => {
    removeEventListener("storage", onChange);
    removeEventListener(CHANGE_EVENT, onChange);
  };
}

function applyTheme(theme: Theme) {
  const query = matchMedia("(prefers-color-scheme: dark)");
  const resolved = resolveTheme(theme, query.matches);
  const root = document.documentElement;
  root.classList.toggle("dark", resolved === "dark");
  root.style.colorScheme = resolved;
  // Status bar follows the page: a hand-picked theme pins both tags, "system"
  // hands each tag back to its media query.
  for (const meta of document.querySelectorAll<HTMLMetaElement>('meta[name="theme-color"]')) {
    const scheme = meta.media.includes("dark") ? "dark" : "light";
    meta.content = THEME_COLORS[theme === "system" ? scheme : resolved];
  }
}

export function ThemeToggle() {
  // The server snapshot is "system"; the inline script in Layout.astro has already
  // applied the stored theme before paint, so hydration never flashes.
  const theme = useSyncExternalStore(subscribe, readStoredTheme, () => "system" as const);

  useEffect(() => {
    applyTheme(theme);
    if (theme !== "system") return undefined;
    const query = matchMedia("(prefers-color-scheme: dark)");
    const onChange = () => applyTheme("system");
    query.addEventListener("change", onChange);
    return () => query.removeEventListener("change", onChange);
  }, [theme]);

  const Icon = ICONS[theme];
  const next = nextTheme(theme);

  return (
    <Button
      variant="ghost"
      size="icon"
      aria-label={`Theme: ${theme}. Switch to ${next}`}
      onClick={() => storeTheme(next)}
    >
      <Icon aria-hidden="true" />
    </Button>
  );
}
