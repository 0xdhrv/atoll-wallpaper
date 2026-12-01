// One store shared by the stage and every control island on the page. Astro
// hydrates each island as its own React root; they meet here.

import { useSyncExternalStore } from "react";

import { dayOfYear } from "@/lib/atoll/color";
import type { DesktopItem } from "@/lib/atoll/desktop";
import { DEFAULT_SETTINGS, type ThemeSettings } from "@/lib/atoll/terrain";

export type LightMode = "clock" | "manual";

export interface AtollState {
  themeId: string;
  settings: ThemeSettings;
  light: { mode: LightMode; minutes: number };
  /** Day of the year: it moves sunrise and sunset. */
  day: number;
  namedIslands: boolean;
  outlines: boolean;
  items: DesktopItem[];
  selected: string | null;
  /** Arrow keys steer the first visitor. */
  helm: boolean;
  /** The pretend screen, in points. Set by the stage. */
  screen: { w: number; h: number };
  /** True once the stage has a WebGL context. */
  ready: boolean;
  webglFailed: boolean;
  /** UI sounds. Saved per browser. */
  sound: boolean;
}

const nowMinutes = () => {
  const d = new Date();
  return d.getHours() * 60 + d.getMinutes();
};

/**
 * What the server renders and what every island hydrates against: no clock, no
 * media queries, so the HTML matches. `startClientState` moves to the real
 * time once the stage mounts.
 */
const INITIAL: AtollState = {
  themeId: "beach",
  settings: DEFAULT_SETTINGS,
  light: { mode: "clock", minutes: 12 * 60 },
  day: 80,
  namedIslands: true,
  outlines: false,
  items: [],
  selected: null,
  helm: false,
  screen: { w: 1280, h: 800 },
  ready: false,
  webglFailed: false,
  sound: true,
};

const SOUND_KEY = "atoll-sound";

let state = INITIAL;

const listeners = new Set<() => void>();

export function getState(): AtollState {
  return state;
}

export function setState(patch: Partial<AtollState> | ((s: AtollState) => Partial<AtollState>)) {
  const next = typeof patch === "function" ? patch(state) : patch;
  state = { ...state, ...next };
  for (const l of listeners) l();
}

export function setSettings(patch: Partial<ThemeSettings>) {
  setState((s) => ({ settings: { ...s.settings, ...patch } }));
}

export function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => listeners.delete(listener);
}

export function useAtoll<T>(select: (s: AtollState) => T): T {
  return useSyncExternalStore(
    subscribe,
    () => select(state),
    () => select(INITIAL),
  );
}

export function followClock() {
  setState({ light: { mode: "clock", minutes: nowMinutes() } });
}

export function tickClock() {
  if (state.light.mode === "clock") setState({ light: { mode: "clock", minutes: nowMinutes() } });
}

/** Local time, today's date and the motion preference, once, on the client. */
export function startClientState() {
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  let sound = true;
  try {
    sound = localStorage.getItem(SOUND_KEY) !== "off";
  } catch {
    // Storage can be blocked; sound stays on for this page.
  }
  setState((s) => ({
    day: dayOfYear(new Date()),
    light: s.light.mode === "clock" ? { mode: "clock", minutes: nowMinutes() } : s.light,
    settings: reduce ? { ...s.settings, visitors: false } : s.settings,
    sound,
  }));
}

export function setSound(on: boolean) {
  setState({ sound: on });
  try {
    localStorage.setItem(SOUND_KEY, on ? "on" : "off");
  } catch {
    // Storage can be blocked; the choice holds until reload.
  }
}
