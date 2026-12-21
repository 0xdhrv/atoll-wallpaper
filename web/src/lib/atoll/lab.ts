// Scene Lab: pure helpers for authoring new scenes. A lab config is everything
// the lab renders from, seed included, so a saved config redraws the same scene.

import { contrastRatio, hexToRGB, WHITE } from "./color";
import { clampItem, ICON_SIZE, MENU_BAR, type DesktopItem, type ItemKind } from "./desktop";
import { mulberry32, type ThemeSettings } from "./terrain";
import type {
  Bands,
  DecorationKind,
  GeneratorKind,
  PaletteHex,
  ThemeDefinition,
  ThemeStyle,
  VisitorKind,
} from "./themes";

export interface LabConfig {
  theme: ThemeDefinition;
  settings: ThemeSettings;
  seed: number;
  itemCount: number;
  /** Minutes after midnight. */
  minutes: number;
}

/** The lab's pretend screen, in points. Fixed, so a seed always lays out the same desktop. */
export const LAB_SCREEN = { w: 1440, h: 900 } as const;

export const GENERATORS: readonly GeneratorKind[] = ["shore", "canopy", "clearing"];
export const STYLES: readonly ThemeStyle[] = ["painted", "ink", "dunes"];
export const PRIORITIES: readonly ThemeDefinition["priority"][] = ["P0", "P1", "P2"];
export const VISITORS: readonly VisitorKind[] = [
  "kayak",
  "kiteFlier",
  "duck",
  "birds",
  "sailboat",
  "petals",
  "seal",
  "koi",
  "butterflies",
  "leaves",
  "tumbleweed",
  "turtle",
  "cat",
];
export const DECORATIONS: readonly DecorationKind[] = [
  "rock",
  "lilyPad",
  "iceberg",
  "coral",
  "flower",
  "cactus",
  "palm",
  "reed",
  "yarn",
  "pawPrints",
];
export const PALETTE_KEYS = ["plate", "edge", "line", "near", "far", "accent", "shadow"] as const;

/** Band knobs and their tested bounds. The app's standard bands are −12, 8, 60. */
export const BAND_RANGES: Record<keyof Bands, { min: number; max: number }> = {
  plate: { min: -24, max: -8 },
  line: { min: 2, max: 16 },
  near: { min: 24, max: 120 },
};

export const STANDARD_BANDS: Bands = { plate: -12, line: 8, near: 60 };

const isStandard = (b: Bands) =>
  b.plate === STANDARD_BANDS.plate &&
  b.line === STANDARD_BANDS.line &&
  b.near === STANDARD_BANDS.near;

/** Theme file contents in Atoll/Themes key order, with defaults left out. */
export interface ThemeFile {
  id: string;
  name: string;
  generator: GeneratorKind;
  priority: ThemeDefinition["priority"];
  style?: ThemeStyle;
  visitor?: VisitorKind;
  palette: PaletteHex;
  dusk?: PaletteHex;
  bands?: Bands;
  decorations?: DecorationKind[];
}

const upperPalette = (p: PaletteHex): PaletteHex => {
  const out = {} as PaletteHex;
  for (const k of PALETTE_KEYS) out[k] = p[k].toUpperCase();
  return out;
};

export function themeFile(theme: ThemeDefinition): ThemeFile {
  return {
    id: theme.id,
    name: theme.name,
    generator: theme.generator,
    priority: theme.priority,
    ...(theme.style === "painted" ? {} : { style: theme.style }),
    ...(theme.visitor ? { visitor: theme.visitor } : {}),
    palette: upperPalette(theme.palette),
    ...(theme.dusk ? { dusk: upperPalette(theme.dusk) } : {}),
    ...(isStandard(theme.bands) ? {} : { bands: { ...theme.bands } }),
    ...(theme.decorations.length > 0 ? { decorations: [...theme.decorations] } : {}),
  };
}

/** The theme as an Atoll/Themes/*.json file: two-space indent, trailing newline. */
export function themeJSON(theme: ThemeDefinition): string {
  return `${JSON.stringify(themeFile(theme), null, 2)}\n`;
}

/** Lowest WCAG contrast of every plate colour against Finder's white label text. */
export function plateContrast(theme: Pick<ThemeDefinition, "palette" | "dusk">): number {
  let c = contrastRatio(hexToRGB(theme.palette.plate), WHITE);
  if (theme.dusk) c = Math.min(c, contrastRatio(hexToRGB(theme.dusk.plate), WHITE));
  return c;
}

/** The app refuses themes below 4.5:1 at load time. */
export const isLegible = (theme: Pick<ThemeDefinition, "palette" | "dusk">) =>
  plateContrast(theme) >= 4.5;

export const THEME_ID = /^[a-z0-9-]+$/;

// MARK: - Share links

const SHARE_PREFIX = "atoll://scene?c=";

function toBase64Url(text: string): string {
  const bytes = new TextEncoder().encode(text);
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

function fromBase64Url(text: string): string {
  const b64 = text.replaceAll("-", "+").replaceAll("_", "/");
  const padded = b64 + "=".repeat((4 - (b64.length % 4)) % 4);
  const bin = atob(padded);
  const bytes = Uint8Array.from(bin, (ch) => ch.charCodeAt(0));
  return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
}

/**
 * `atoll://scene?c=<payload>`: the payload is base64url (no padding) of the
 * UTF-8 theme file JSON. The app decodes exactly this.
 */
export function shareLink(theme: ThemeDefinition): string {
  return SHARE_PREFIX + toBase64Url(JSON.stringify(themeFile(theme)));
}

const HEX = /^#[0-9a-f]{6}$/i;

function readPalette(v: unknown): PaletteHex | null {
  if (typeof v !== "object" || v === null) return null;
  const rec = v as Record<string, unknown>;
  const out = {} as PaletteHex;
  for (const k of PALETTE_KEYS) {
    const c = rec[k];
    if (typeof c !== "string" || !HEX.test(c)) return null;
    out[k] = c.toUpperCase();
  }
  return out;
}

/** A theme file object (from a share link or Atoll/Themes) as a ThemeDefinition, or null. */
export function parseThemeFile(v: unknown): ThemeDefinition | null {
  if (typeof v !== "object" || v === null) return null;
  const f = v as Record<string, unknown>;
  if (typeof f["id"] !== "string" || !THEME_ID.test(f["id"])) return null;
  if (typeof f["name"] !== "string" || f["name"].trim() === "") return null;
  const generator = f["generator"];
  if (!GENERATORS.includes(generator as GeneratorKind)) return null;
  const palette = readPalette(f["palette"]);
  if (!palette) return null;
  const dusk = f["dusk"] === undefined ? undefined : readPalette(f["dusk"]);
  if (dusk === null) return null;
  const priority = PRIORITIES.includes(f["priority"] as ThemeDefinition["priority"])
    ? (f["priority"] as ThemeDefinition["priority"])
    : "P0";
  const style = STYLES.includes(f["style"] as ThemeStyle) ? (f["style"] as ThemeStyle) : "painted";
  const visitor = VISITORS.includes(f["visitor"] as VisitorKind)
    ? (f["visitor"] as VisitorKind)
    : undefined;
  const decorations = Array.isArray(f["decorations"])
    ? f["decorations"].filter((d): d is DecorationKind => DECORATIONS.includes(d as DecorationKind))
    : [];
  const b = f["bands"] as Partial<Bands> | undefined;
  const bands: Bands = {
    plate: typeof b?.plate === "number" ? b.plate : STANDARD_BANDS.plate,
    line: typeof b?.line === "number" ? b.line : STANDARD_BANDS.line,
    near: typeof b?.near === "number" ? b.near : STANDARD_BANDS.near,
  };
  return {
    id: f["id"],
    name: f["name"],
    generator: generator as GeneratorKind,
    priority,
    palette,
    ...(dusk ? { dusk } : {}),
    bands,
    ...(visitor ? { visitor } : {}),
    style,
    decorations,
  };
}

export function parseShareLink(url: string): ThemeDefinition | null {
  if (!url.startsWith(SHARE_PREFIX)) return null;
  try {
    return parseThemeFile(JSON.parse(fromBase64Url(url.slice(SHARE_PREFIX.length))));
  } catch {
    return null;
  }
}

// MARK: - Seeded desktop

const GRID_X = 104;
const GRID_Y = 100;

const FOLDERS = ["Projects", "Invoices", "Trip photos", "Archive", "Clients", "Music", "Drafts"];
const FILES: readonly [string, ItemKind][] = [
  ["notes.md", "doc"],
  ["moodboard.png", "image"],
  ["Résumé.pdf", "pdf"],
  ["Screenshot 2026-12-18 at 09.41.png", "image"],
  ["receipt.pdf", "pdf"],
  ["backup.zip", "archive"],
  ["todo.txt", "doc"],
  ["IMG_4471.heic", "image"],
];

/**
 * A believable desktop from `seed`: a Finder column on the right, a few small
 * grid clusters and some loners. Same seed, count and screen, same desktop.
 */
export function seededItems(seed: number, count: number, w: number, h: number): DesktopItem[] {
  const rng = mulberry32(seed);
  const pick = <T>(list: readonly T[]) => list[Math.floor(rng() * list.length)]!;
  const spots: { x: number; y: number }[] = [];
  const free = (x: number, y: number) => spots.every((s) => Math.hypot(s.x - x, s.y - y) > 90);
  const minY = MENU_BAR + ICON_SIZE / 2 + 32;

  // The right-hand column Finder fills first.
  const column = Math.min(count, Math.floor(rng() * 4) + (count > 6 ? 2 : 1));
  for (let i = 0; i < column; i++) spots.push({ x: w - 70, y: minY + 24 + i * GRID_Y });

  // Clusters of two to four on the grid, then loners.
  let guard = 0;
  while (spots.length < count && guard++ < 400) {
    const cluster = rng() < 0.6 ? 2 + Math.floor(rng() * 3) : 1;
    const ax = 90 + rng() * (w - 300);
    const ay = minY + rng() * (h - minY - 140);
    const cells: [number, number][] = [
      [0, 0],
      [1, 0],
      [0, 1],
      [1, 1],
    ];
    for (let i = 0; i < cluster && spots.length < count; i++) {
      const [cx, cy] = cells[i]!;
      const x = ax + cx * GRID_X;
      const y = ay + cy * GRID_Y;
      if (x < w - 160 && y < h - 80 && free(x, y)) spots.push({ x, y });
    }
  }

  return spots.map((s, i) => {
    const folder = rng() < 0.35;
    const [name, kind] = folder ? [pick(FOLDERS), "folder" as ItemKind] : pick(FILES);
    return clampItem({ id: `lab-${i}`, name, kind, x: s.x, y: s.y }, w, h);
  });
}

/** A fresh seed for a new variation. */
export const randomSeed = () => Math.floor(Math.random() * 0xffffffff) >>> 0;
