// The terrain field on the CPU, ported from Atoll/Core/Terrain.swift. Everything
// here is in points; the GPU bake gets the same shapes in pixels.

import type { Bands, GeneratorKind, ThemeDefinition } from "./themes";

export interface Rect {
  x: number;
  y: number;
  w: number;
  h: number;
}

export interface Point {
  x: number;
  y: number;
}

/** One rounded rect in the field. `t` is growth, 0 (no land) to 1 (full island). */
export interface TerrainShape {
  cx: number;
  cy: number;
  hw: number;
  hh: number;
  t: number;
}

export interface ThemeSettings {
  /** Percent, 40–100. */
  brightness: number;
  /** Points, 32–160. */
  distance: number;
  /** 0–100. */
  winding: number;
  /** Points, 32–160. */
  cloudSize: number;
  /** Percent, 0–100. */
  cloudCover: number;
  visitors: boolean;
  pixelArt: boolean;
  /** Points per pixel-art pixel, 2–8. */
  pixelSize: number;
  /** Isometric view: raised tile islands and 3D visitors. Shore scenes only. */
  iso: boolean;
  /** Isometric cliff height in points, 8–32. */
  height: number;
}

export const DEFAULT_SETTINGS: ThemeSettings = {
  brightness: 100,
  distance: 44,
  winding: 22,
  cloudSize: 44,
  cloudCover: 18,
  visitors: true,
  pixelArt: true,
  pixelSize: 4,
  iso: false,
  height: 24,
};

export interface TerrainParams {
  generator: GeneratorKind;
  /** Distance from icons to the coast, after clamping. */
  distance: number;
  /** What the sliders asked for, before clamping. */
  requested: number;
  /** Coast noise amplitude. */
  windingAmplitude: number;
  seed: number;
  smoothingK: number;
  cornerRadius: number;
  /** Clutter tide: extra shallows width. */
  shallowsExtra: number;
  bands: Bands;
  /** Pixel-art cell, 0 when smooth. */
  pixelCell: number;
}

export const SMOOTHING = 24;
export const CORNER = 12;
/** A label must sit this far inside the plate band. */
export const PLATE_MARGIN = 12;

export const pixelCell = (s: ThemeSettings) => (s.pixelArt ? Math.round(s.pixelSize) : 0);

/**
 * Smallest distance that still keeps a dry plate under every label rect plus
 * 12 pt, whatever the sliders say: the band, the margin, the rounded corner,
 * the coast noise, pixel snapping and 3 pt of bake error.
 */
export function minimumDistance(amplitude: number, bands: Bands, cell = 0): number {
  const root2 = Math.SQRT2;
  return -bands.plate + PLATE_MARGIN + (root2 - 1) * CORNER + amplitude + (cell * root2) / 2 + 3;
}

/** Clutter tide: the shallows widen as the desktop fills. */
export function clutterTide(itemCount: number): number {
  if (itemCount <= 10) return 0;
  if (itemCount <= 30) return 20;
  return 40;
}

/** FNV-1a, 32-bit. Stable seeds from strings. */
export function fnv1a(text: string): number {
  let h = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 0x01000193);
  }
  return h >>> 0;
}

export function terrainParams(
  theme: ThemeDefinition,
  settings: ThemeSettings,
  itemCount: number,
  displayID = "atoll-web",
): TerrainParams {
  let requested: number;
  let amplitude: number;
  switch (theme.generator) {
    case "shore":
      requested = settings.distance;
      amplitude = settings.winding * 0.24;
      break;
    case "clearing":
      requested = settings.distance;
      amplitude = 14;
      break;
    case "canopy":
      requested = settings.cloudSize;
      amplitude = 8;
      break;
  }
  const cell = pixelCell(settings);
  return {
    generator: theme.generator,
    distance: Math.max(requested, minimumDistance(amplitude, theme.bands, cell)),
    requested,
    windingAmplitude: amplitude,
    seed: fnv1a(`${theme.id}|${displayID}`),
    smoothingK: SMOOTHING,
    cornerRadius: CORNER,
    shallowsExtra: clutterTide(itemCount),
    bands: theme.bands,
    pixelCell: cell,
  };
}

export function smoothMin(a: number, b: number, k: number): number {
  if (k <= 0) return Math.min(a, b);
  const h = Math.max(k - Math.abs(a - b), 0) / k;
  return Math.min(a, b) - h * h * k * 0.25;
}

/** Signed distance to a rounded box (half-size hw × hh, radius r) at the origin. */
export function sdRoundBox(px: number, py: number, hw: number, hh: number, radius: number): number {
  const r = Math.min(radius, hw, hh);
  const qx = Math.abs(px) - hw + r;
  const qy = Math.abs(py) - hh + r;
  return Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - r;
}

/** Field value at `p`, before coast noise. Negative is land. */
export function fieldValue(
  p: Point,
  shapes: readonly TerrainShape[],
  params: TerrainParams,
): number {
  let d = 1e9;
  for (const s of shapes) {
    const box = sdRoundBox(
      p.x - s.cx,
      p.y - s.cy,
      s.hw * s.t,
      s.hh * s.t,
      params.cornerRadius * s.t,
    );
    const di = box - params.distance * s.t + (1 - s.t) * (params.windingAmplitude + 8);
    d = smoothMin(d, di, params.smoothingK);
  }
  return d;
}

/** Distance from `p` to the nearest rect edge; 0 inside. */
export function distanceToRects(p: Point, rects: readonly Rect[]): number {
  let best = Number.POSITIVE_INFINITY;
  for (const r of rects) {
    const dx = Math.max(r.x - p.x, 0, p.x - (r.x + r.w));
    const dy = Math.max(r.y - p.y, 0, p.y - (r.y + r.h));
    best = Math.min(best, Math.hypot(dx, dy));
  }
  return best;
}

export const shapeFromRect = (r: Rect, t = 1): TerrainShape => ({
  cx: r.x + r.w / 2,
  cy: r.y + r.h / 2,
  hw: r.w / 2,
  hh: r.h / 2,
  t,
});

export function unionRect(a: Rect, b: Rect): Rect {
  const x = Math.min(a.x, b.x);
  const y = Math.min(a.y, b.y);
  return {
    x,
    y,
    w: Math.max(a.x + a.w, b.x + b.w) - x,
    h: Math.max(a.y + a.h, b.y + b.h) - y,
  };
}

/** Groups rects that share an island, approximating the coast with a join distance. */
export function islandGroups(rects: readonly Rect[], joinDistance: number): number[][] {
  const parent = rects.map((_, i) => i);
  const find = (i: number): number => {
    while (parent[i] !== i) {
      parent[i] = parent[parent[i]!]!;
      i = parent[i]!;
    }
    return i;
  };
  for (let i = 0; i < rects.length; i++) {
    for (let j = i + 1; j < rects.length; j++) {
      const a = rects[i]!;
      const b = rects[j]!;
      const dx = Math.max(a.x - (b.x + b.w), 0, b.x - (a.x + a.w));
      const dy = Math.max(a.y - (b.y + b.h), 0, b.y - (a.y + a.h));
      if (Math.hypot(dx, dy) < joinDistance) parent[find(i)] = find(j);
    }
  }
  const groups = new Map<number, number[]>();
  rects.forEach((_, i) => {
    const root = find(i);
    groups.set(root, [...(groups.get(root) ?? []), i]);
  });
  return [...groups.values()].toSorted((a, b) => a[0]! - b[0]!);
}

/** Seeded PRNG (mulberry32), 0...1. */
export function mulberry32(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
