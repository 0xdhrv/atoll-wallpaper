// Colour and time-of-day lighting, ported from Atoll/Core/Theme.swift and Lighting.swift.

import type { PaletteHex, ThemeDefinition } from "./themes";

export interface RGB {
  r: number;
  g: number;
  b: number;
}

export interface OKLab {
  L: number;
  a: number;
  b: number;
}

export type Palette = Record<keyof PaletteHex, RGB>;

const KEYS = ["plate", "edge", "line", "near", "far", "accent", "shadow"] as const;

export const WHITE: RGB = { r: 1, g: 1, b: 1 };

export function hexToRGB(hex: string): RGB {
  const v = Number.parseInt(hex.replace("#", ""), 16);
  return { r: ((v >> 16) & 0xff) / 255, g: ((v >> 8) & 0xff) / 255, b: (v & 0xff) / 255 };
}

export function rgbToHex({ r, g, b }: RGB): string {
  const h = (c: number) =>
    Math.round(c * 255)
      .toString(16)
      .padStart(2, "0");
  return `#${h(r)}${h(g)}${h(b)}`.toUpperCase();
}

export function toPalette(p: PaletteHex): Palette {
  const out = {} as Palette;
  for (const k of KEYS) out[k] = hexToRGB(p[k]);
  return out;
}

const toLinear = (c: number) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
const toGamma = (c: number) => (c <= 0.0031308 ? 12.92 * c : 1.055 * c ** (1 / 2.4) - 0.055);

/** WCAG 2 relative luminance. */
export function luminance(c: RGB): number {
  return 0.2126 * toLinear(c.r) + 0.7152 * toLinear(c.g) + 0.0722 * toLinear(c.b);
}

/** WCAG 2 contrast ratio, 1...21. */
export function contrastRatio(a: RGB, b: RGB): number {
  const la = luminance(a);
  const lb = luminance(b);
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}

export function toOKLab(c: RGB): OKLab {
  const r = toLinear(c.r);
  const g = toLinear(c.g);
  const b = toLinear(c.b);
  const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  return {
    L: 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
    a: 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
    b: 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s,
  };
}

const chroma = (c: OKLab) => Math.hypot(c.a, c.b);
function hue(c: OKLab): number {
  const h = (Math.atan2(c.b, c.a) * 180) / Math.PI;
  return h < 0 ? h + 360 : h;
}
function lch(L: number, C: number, H: number): OKLab {
  const r = (H * Math.PI) / 180;
  return { L, a: C * Math.cos(r), b: C * Math.sin(r) };
}

function linearRGB(c: OKLab): [number, number, number] {
  const l = (c.L + 0.3963377774 * c.a + 0.2158037573 * c.b) ** 3;
  const m = (c.L - 0.1055613458 * c.a - 0.0638541728 * c.b) ** 3;
  const s = (c.L - 0.0894841775 * c.a - 1.291485548 * c.b) ** 3;
  return [
    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s,
  ];
}

const fits = (v: [number, number, number]) => v.every((x) => x >= -1e-6 && x <= 1 + 1e-6);

/** Back to sRGB. Out-of-gamut colours keep L and H and lose chroma until they fit. */
export function fromOKLab(input: OKLab): RGB {
  let c: OKLab = { L: Math.min(Math.max(input.L, 0), 1), a: input.a, b: input.b };
  if (!fits(linearRGB(c))) {
    let lo = 0;
    let hi = chroma(c);
    const h = hue(c);
    for (let i = 0; i < 24; i++) {
      const mid = (lo + hi) / 2;
      if (fits(linearRGB(lch(c.L, mid, h)))) lo = mid;
      else hi = mid;
    }
    c = lch(c.L, lo, h);
  }
  const [r, g, b] = linearRGB(c);
  const clamp = (x: number) => Math.min(Math.max(toGamma(Math.max(x, 0)), 0), 1);
  return { r: clamp(r), g: clamp(g), b: clamp(b) };
}

// MARK: - Time of day

export type LightPhase = "dawn" | "day" | "dusk" | "night";

export interface Lighting {
  dawn: number;
  day: number;
  dusk: number;
  night: number;
}

function normalise(l: Lighting): Lighting {
  const sum = Math.max(l.dawn + l.day + l.dusk + l.night, 1e-9);
  return { dawn: l.dawn / sum, day: l.day / sum, dusk: l.dusk / sum, night: l.night / sum };
}

/** 0 in daylight, 1 at night. Drives stars, glowing foam and fireflies. */
export const nightness = (l: Lighting) => l.night + 0.35 * (l.dawn + l.dusk);
/** Sunrise and sunset light. Drives the warm glint on the water. */
export const golden = (l: Lighting) => l.dawn + l.dusk;

export function dominantPhase(l: Lighting): LightPhase {
  const all: [LightPhase, number][] = [
    ["dawn", l.dawn],
    ["day", l.day],
    ["dusk", l.dusk],
    ["night", l.night],
  ];
  return all.reduce((a, b) => (b[1] > a[1] ? b : a))[0];
}

/** Approximate sunrise and sunset in minutes after midnight, mid-northern latitude. */
export function sunTimes(day: number): { sunrise: number; sunset: number } {
  const hours = 12 + 3 * Math.sin((2 * Math.PI * (day - 80)) / 365);
  const noon = 12.5 * 60;
  return { sunrise: noon - hours * 30, sunset: noon + hours * 30 };
}

/** The light at a local time. Dawn and dusk each take about an hour. */
export function lighting(minutes: number, day: number): Lighting {
  const { sunrise: rise, sunset: set } = sunTimes(day);
  const ramp = (x: number, a: number, b: number) => {
    const t = Math.min(Math.max((x - a) / (b - a), 0), 1);
    return t * t * (3 - 2 * t);
  };
  if (minutes < (rise + set) / 2) {
    const intoDawn = ramp(minutes, rise - 70, rise - 10);
    const intoDay = ramp(minutes, rise + 10, rise + 70);
    return normalise({
      dawn: intoDawn * (1 - intoDay),
      day: intoDay,
      dusk: 0,
      night: 1 - intoDawn,
    });
  }
  const intoDusk = ramp(minutes, set - 70, set - 10);
  const intoNight = ramp(minutes, set + 10, set + 70);
  return normalise({
    dawn: 0,
    day: 1 - intoDusk,
    dusk: intoDusk * (1 - intoNight),
    night: intoNight,
  });
}

export function dayOfYear(date: Date): number {
  const start = new Date(date.getFullYear(), 0, 0);
  return Math.floor((date.getTime() - start.getTime()) / 86_400_000);
}

// MARK: - Palettes per phase

/**
 * Scales lightness and chroma, then tints part of the way toward the light. Tinting, not
 * turning the hue: blue on its way to orange would pass through green.
 */
function relight(rgb: RGB, L: number, C: number, h: number, pull: number): RGB {
  const c = toOKLab(rgb);
  const own = chroma(c) * C;
  const from = lch(c.L * L, own, hue(c));
  const light = lch(c.L * L, 0.1 * C, h);
  const mixed = {
    L: from.L,
    a: from.a + (light.a - from.a) * pull,
    b: from.b + (light.b - from.b) * pull,
  };
  return fromOKLab(lch(c.L * L, Math.max(chroma(mixed), own * 0.7), hue(mixed)));
}

function lit(
  p: Palette,
  o: { plateL: number; waterL: number; C: number; hue: number; pull: number },
  line: RGB,
  accent: RGB,
): Palette {
  return {
    plate: relight(p.plate, o.plateL, o.C, o.hue, o.pull * 0.6),
    edge: relight(p.edge, o.waterL + 0.05, o.C, o.hue, o.pull),
    line,
    near: relight(p.near, o.waterL, o.C, o.hue, o.pull),
    far: relight(p.far, o.waterL, o.C, o.hue, o.pull),
    accent,
    shadow: relight(p.shadow, o.waterL * 0.9, o.C, o.hue, o.pull),
  };
}

/** Every plate keeps at least 4.5:1 against white label text: lower L, keep H. */
export function ensurePlateContrast(p: Palette): Palette {
  const c = toOKLab(p.plate);
  let plate = p.plate;
  for (let i = 0; i < 100 && contrastRatio(plate, WHITE) < 4.55; i++) {
    c.L -= 0.005;
    plate = fromOKLab(c);
  }
  return { ...p, plate };
}

export function paletteForPhase(theme: ThemeDefinition, phase: LightPhase): Palette {
  const base = toPalette(theme.palette);
  // Among trees the accent is a sunlit leaf, not a sparkle, so low sun warms it instead of replacing it.
  const leaves = theme.generator === "clearing" && theme.style !== "dunes";
  switch (phase) {
    case "day":
      return base;
    case "dawn":
      return ensurePlateContrast(
        lit(
          base,
          { plateL: 0.94, waterL: 0.9, C: 0.95, hue: 15, pull: 0.16 },
          relight(base.line, 0.98, 1, 20, 0.5),
          leaves ? relight(base.accent, 1, 1, 60, 0.3) : fromOKLab(lch(0.9, 0.07, 60)),
        ),
      );
    case "dusk":
      return ensurePlateContrast(
        lit(
          base,
          { plateL: 0.86, waterL: 0.78, C: 1.05, hue: 45, pull: 0.25 },
          relight(base.line, 0.95, 1, 55, 0.6),
          leaves ? relight(base.accent, 0.95, 1.1, 75, 0.5) : fromOKLab(lch(0.86, 0.13, 75)),
        ),
      );
    case "night":
      if (theme.dusk) return ensurePlateContrast(toPalette(theme.dusk));
      return ensurePlateContrast(
        lit(
          base,
          { plateL: 0.66, waterL: 0.5, C: 0.6, hue: 255, pull: 0.35 },
          // Foam glows faintly cyan at night, clouds and tree shadows don't; stars are warm white.
          theme.generator === "shore"
            ? fromOKLab(lch(0.8, 0.09, 195))
            : relight(base.line, theme.generator === "canopy" ? 0.8 : 0.5, 0.6, 255, 0.35),
          fromOKLab(lch(0.95, 0.04, 90)),
        ),
      );
  }
}

/** The palette for a moment: phases blended in OKLab, then the plate guard. */
export function paletteForLighting(theme: ThemeDefinition, light: Lighting): Palette {
  const parts = (["dawn", "day", "dusk", "night"] as const)
    .map((phase) => [phase, light[phase]] as const)
    .filter(([, w]) => w > 0.0001);
  if (parts.length === 0) return toPalette(theme.palette);
  if (parts.length === 1) return paletteForPhase(theme, parts[0]![0]);
  const palettes = parts.map(([phase, w]) => [paletteForPhase(theme, phase), w] as const);
  const out = {} as Palette;
  for (const k of KEYS) {
    const sum: OKLab = { L: 0, a: 0, b: 0 };
    for (const [p, w] of palettes) {
      const c = toOKLab(p[k]);
      sum.L += c.L * w;
      sum.a += c.a * w;
      sum.b += c.b * w;
    }
    out[k] = fromOKLab(sum);
  }
  return ensurePlateContrast(out);
}
