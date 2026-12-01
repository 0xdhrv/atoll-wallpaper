export const THEME_STORAGE_KEY = "theme";

/** Browser chrome and status bar colours: the page background in each scheme. */
export const THEME_COLORS = { light: "#ffffff", dark: "#0a0a0a" } as const;

const THEMES = ["light", "dark", "system"] as const;

export type Theme = (typeof THEMES)[number];

export function parseTheme(value: string | null | undefined): Theme {
  return THEMES.find((theme) => theme === value) ?? "system";
}

export function resolveTheme(theme: Theme, systemPrefersDark: boolean): "light" | "dark" {
  if (theme === "system") return systemPrefersDark ? "dark" : "light";
  return theme;
}

export function nextTheme(theme: Theme): Theme {
  return THEMES[(THEMES.indexOf(theme) + 1) % THEMES.length] ?? "system";
}
