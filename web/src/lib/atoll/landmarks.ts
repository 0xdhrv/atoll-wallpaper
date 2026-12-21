// The desktop read into the scene, ported from Atoll/Core/Landmarks.swift:
// what an item is, how old it is and where its neighbours sit become landmarks
// in the water around it. Shore scenes only. Everything here is in points.

import type { ItemKind } from "./desktop";
import { distanceToRects, fnv1a, islandGroups, type Point, type Rect } from "./terrain";
import { RULES, type Bounds, type FieldSampler } from "./visitors";

export type LandmarkKind =
  | "lighthouse"
  | "volcano"
  | "stone"
  | "bridge"
  | "bottle"
  | "ferry"
  | "steam";

/** Half extent of the sprite, points. */
export const LANDMARK_SIZE: Record<LandmarkKind, number> = {
  lighthouse: 14,
  volcano: 18,
  stone: 5,
  bridge: 13,
  bottle: 10,
  ferry: 30,
  steam: 30,
};

/** Model height in points in the isometric view; 0 draws the flat sprite. */
export const LANDMARK_ISO_HEIGHT: Record<LandmarkKind, number> = {
  lighthouse: 26,
  volcano: 14,
  stone: 2,
  bridge: 0,
  bottle: 4,
  ferry: 9,
  steam: 0,
};

/** Shader switch index; matches the Metal shader. */
export const LANDMARK_SPRITE: Record<LandmarkKind, number> = {
  lighthouse: 26,
  volcano: 27,
  stone: 28,
  bridge: 29,
  ferry: 30,
  bottle: 31,
  steam: 32,
};

export interface Landmark {
  kind: LandmarkKind;
  x: number;
  y: number;
  /** Radians. Bridges run along it; bottles drift in against it. */
  heading: number;
  /** Seeds shape and sway. */
  phase: number;
  /** The desktop item it belongs to, when there is one. */
  itemId?: string;
}

/** A ferry's crossing between two coasts. */
export interface FerryRoute {
  from: Point;
  to: Point;
  /** Seconds, so ferries on one screen don't sail in step. */
  offset: number;
}

export const FERRY_SPEED = 14;
export const FERRY_DWELL = 6;

const easeInOut = (x: number) => (x < 0.5 ? 4 * x * x * x : 1 - (-2 * x + 2) ** 3 / 2);

/** Where the ferry is at `time`: it waits at each end, then crosses with an ease. */
export function ferryPosition(
  route: FerryRoute,
  time: number,
): { x: number; y: number; heading: number } {
  const { from, to } = route;
  const dx = to.x - from.x;
  const dy = to.y - from.y;
  const length = Math.hypot(dx, dy);
  const out = Math.atan2(dy, dx);
  if (length <= 0) return { ...from, heading: out };
  const travel = length / FERRY_SPEED;
  const cycle = 2 * (travel + FERRY_DWELL);
  let t = (time + route.offset) % cycle;
  if (t < 0) t += cycle;
  const at = (k: number, heading: number) => ({
    x: from.x + dx * k,
    y: from.y + dy * k,
    heading,
  });
  if (t < FERRY_DWELL) return at(0, out);
  t -= FERRY_DWELL;
  if (t < travel) return at(easeInOut(t / travel), out);
  t -= travel;
  if (t < FERRY_DWELL) return at(1, out + Math.PI);
  t -= FERRY_DWELL;
  return at(1 - easeInOut(t / travel), out + Math.PI);
}

/** One desktop item as the landmark planner sees it. */
export interface LandmarkItem {
  id: string;
  kind: ItemKind;
  name: string;
  /** Milliseconds since the epoch. */
  modified?: number | undefined;
  /** Icon and label. */
  bounds: Rect;
}

export interface DesktopFeatures {
  landmarks: Landmark[];
  ferries: FerryRoute[];
}

export const LANDMARK_RULES = {
  /** Water gaps up to this many points get a bridge; longer ones a ferry. */
  bridgeSpan: 200,
  ferrySpan: 1000,
  maxBridges: 6,
  maxFerries: 3,
  maxBottles: 6,
  /** Screenshots modified within this many milliseconds wash up in a bottle. */
  bottleAge: 48 * 3600 * 1000,
  /** Planning gives up above this many items: the desktop is a grid, not islands. */
  maxItems: 300,
};

const NONE: DesktopFeatures = { landmarks: [], ferries: [] };

const SCREENSHOT_PREFIXES = [
  "screenshot",
  "screen shot",
  "cleanshot",
  "bildschirmfoto",
  "capture d",
  "captura de pantalla",
  "schermafbeelding",
  "istantanea schermo",
  "skärmavbild",
  "skjermbilde",
];

/** macOS and common tools name screenshots like this, in a few languages. */
export function isScreenshot(name: string): boolean {
  const n = name.toLowerCase();
  return SCREENSHOT_PREFIXES.some((p) => n.startsWith(p));
}

/** Finder names a new alias "<original> alias"; other locales vary, so only that suffix is trusted. */
export function aliasOriginalName(name: string): string | undefined {
  const suffix = " alias";
  if (!name.toLowerCase().endsWith(suffix) || name.length <= suffix.length) return undefined;
  return name.slice(0, -suffix.length);
}

const center = (r: Rect): Point => ({ x: r.x + r.w / 2, y: r.y + r.h / 2 });
const dist = (a: Point, b: Point) => Math.hypot(a.x - b.x, a.y - b.y);

/**
 * Lighthouses, volcanoes, stepping stones, bridges, ferries and bottles for one
 * screen. `field` is the coast distance before noise and `amplitude` the noise
 * bound, so every placement holds for any coast the noise can draw.
 * Deterministic for the same inputs.
 */
export function planDesktopFeatures(
  items: readonly LandmarkItem[],
  bounds: Bounds,
  distance: number,
  amplitude: number,
  field: FieldSampler,
  now: number,
): DesktopFeatures {
  if (items.length === 0 || items.length > LANDMARK_RULES.maxItems) return NONE;
  const planner = new Planner(
    items.map((it) => it.bounds),
    bounds,
    amplitude,
    field,
  );

  // An alias reaches its original by stepping stones, so they go down before any bridge.
  items.forEach((item, i) => {
    if (item.kind === "alias") planner.stones(i, items);
  });

  // Then bridges and ferries: they need the straightest water.
  let bridges = 0;
  const ferries: FerryRoute[] = [];
  for (const link of islandLinks(items, distance, amplitude, field)) {
    if (link.kind === "bridge") {
      if (bridges >= LANDMARK_RULES.maxBridges) continue;
      if (!link.spans.every((s) => planner.clearOfLandmarks(s))) continue;
      bridges++;
      for (const s of link.spans) planner.placed.push(s);
    } else if (ferries.length < LANDMARK_RULES.maxFerries) {
      ferries.push({ ...link.route, offset: ferries.length * 11 });
    }
  }

  let bottles = 0;
  items.forEach((item, i) => {
    if (item.kind === "app") planner.offshore("lighthouse", i, item, 10, 40, 18);
    else if (item.kind === "disk") planner.offshore("volcano", i, item, 18, 70, 30);
    if (
      bottles < LANDMARK_RULES.maxBottles &&
      isScreenshot(item.name) &&
      item.modified !== undefined &&
      now - item.modified < LANDMARK_RULES.bottleAge &&
      planner.offshore("bottle", i, item, 8, 24, 12)
    ) {
      bottles++;
    }
  });
  return { landmarks: planner.placed, ferries };
}

class Planner {
  placed: Landmark[] = [];

  constructor(
    private rects: readonly Rect[],
    private bounds: Bounds,
    private amplitude: number,
    private field: FieldSampler,
  ) {}

  /** No other landmark under this one. */
  clearOfLandmarks(l: Landmark): boolean {
    return !this.placed.some((o) => dist(o, l) < LANDMARK_SIZE[l.kind] + LANDMARK_SIZE[o.kind] + 4);
  }

  private clear(p: Point, size: number): boolean {
    const margin = size + 12;
    if (
      p.x < margin ||
      p.y < margin ||
      p.x > this.bounds.w - margin ||
      p.y > this.bounds.h - margin
    )
      return false;
    if (distanceToRects(p, this.rects) <= size + RULES.iconClearance) return false;
    return !this.placed.some((o) => dist(o, p) < size + LANDMARK_SIZE[o.kind] + 6);
  }

  /** A spot just offshore of `item`'s own coast, nearer to it than to any other item. */
  offshore(
    kind: LandmarkKind,
    index: number,
    item: LandmarkItem,
    lo: number,
    hi: number,
    ideal: number,
  ): boolean {
    const r = item.bounds;
    const c = center(r);
    const others = this.rects.filter((_, i) => i !== index);
    const start = Math.max(r.w, r.h) / 2;
    // Seeded by the item so each one faces its own way, and the same way every read.
    const h = fnv1a(item.id);
    const turn = ((h % 360) * Math.PI) / 180;
    let best: { p: Point; score: number; angle: number } | undefined;
    for (let step = 0; step < 20; step++) {
      const radius = start + step * 8;
      for (let a = 0; a < 32; a++) {
        const angle = turn + (a * Math.PI) / 16;
        const p = {
          x: c.x + Math.cos(angle) * radius,
          y: c.y + Math.sin(angle) * radius,
        };
        const f = this.field(p) - this.amplitude;
        if (f <= lo || f >= hi || !this.clear(p, LANDMARK_SIZE[kind])) continue;
        if (others.length > 0 && distanceToRects(p, [r]) > distanceToRects(p, others)) continue;
        const score = Math.abs(f - ideal) + step * 0.5;
        if (!best || score < best.score) best = { p, score, angle };
      }
    }
    if (!best) return false;
    this.placed.push({
      kind,
      ...best.p,
      heading: best.angle,
      phase: (h % 1000) / 100,
      itemId: item.id,
    });
    return true;
  }

  /** Up to five stones from an alias toward its original, or else its nearest neighbour. */
  stones(index: number, items: readonly LandmarkItem[]) {
    const item = items[index]!;
    const r = item.bounds;
    const originalName = aliasOriginalName(item.name);
    const original =
      originalName === undefined
        ? undefined
        : items.find((o) => o.id !== item.id && o.name === originalName);
    let target: Point;
    if (original) {
      target = center(original.bounds);
    } else {
      let nearest: LandmarkItem | undefined;
      for (const [i, o] of items.entries()) {
        if (i === index) continue;
        if (!nearest || gap(o.bounds, r) < gap(nearest.bounds, r)) nearest = o;
      }
      target = nearest ? center(nearest.bounds) : { x: this.bounds.w / 2, y: this.bounds.h / 2 };
    }
    const c = center(r);
    const dx = target.x - c.x;
    const dy = target.y - c.y;
    const length = Math.hypot(dx, dy);
    if (length <= 1) return;
    const ux = dx / length;
    const uy = dy / length;
    let count = 0;
    let last: Point | undefined;
    let t = Math.max(r.w, r.h) / 2;
    while (t < length && count < 5) {
      t += 3;
      const side = count % 2 === 0 ? 3 : -3;
      const p = { x: c.x + ux * t - uy * side, y: c.y + uy * t + ux * side };
      if (last && dist(p, last) < 13) continue;
      const f = this.field(p) - this.amplitude;
      if (f > 60) break; // past the shallows: the stones stop
      if (f <= 6 || !this.clear(p, LANDMARK_SIZE.stone)) continue;
      this.placed.push({
        kind: "stone",
        ...p,
        heading: Math.atan2(uy, ux),
        phase: count * 1.7,
        itemId: item.id,
      });
      last = p;
      count++;
    }
  }
}

// MARK: - Islands linked by a minimum spanning tree

export type IslandLink =
  | { kind: "bridge"; spans: Landmark[] }
  | { kind: "ferry"; route: Omit<FerryRoute, "offset"> };

/** Gap between two rects, 0 when they touch. */
export function gap(a: Rect, b: Rect): number {
  const dx = Math.max(a.x - (b.x + b.w), 0, b.x - (a.x + a.w));
  const dy = Math.max(a.y - (b.y + b.h), 0, b.y - (a.y + a.h));
  return Math.hypot(dx, dy);
}

/** The closest pair of coordinates between two spans on one axis. */
function axis(a0: number, a1: number, b0: number, b1: number): [number, number] {
  if (a1 < b0) return [a1, b0];
  if (b1 < a0) return [a0, b1];
  const m = (Math.max(a0, b0) + Math.min(a1, b1)) / 2;
  return [m, m];
}

/** The closest pair of points between two rects. */
export function closestPoints(a: Rect, b: Rect): [Point, Point] {
  const x = axis(a.x, a.x + a.w, b.x, b.x + b.w);
  const y = axis(a.y, a.y + a.h, b.y, b.y + b.h);
  return [
    { x: x[0], y: y[0] },
    { x: x[1], y: y[1] },
  ];
}

/**
 * Kruskal over island groups, weighted by the water gap between their closest
 * rects. Each edge becomes a bridge, a ferry, or nothing when the water
 * between them isn't one clean crossing.
 */
export function islandLinks(
  items: readonly LandmarkItem[],
  distance: number,
  amplitude: number,
  field: FieldSampler,
): IslandLink[] {
  const rects = items.map((it) => it.bounds);
  const groups = islandGroups(rects, 2 * distance);
  if (groups.length < 2) return [];

  interface Edge {
    a: number;
    b: number;
    gap: number;
    pa: Point;
    pb: Point;
  }
  const edges: Edge[] = [];
  for (let i = 0; i < groups.length; i++) {
    for (let j = i + 1; j < groups.length; j++) {
      let best: Edge | undefined;
      for (const ri of groups[i]!) {
        for (const rj of groups[j]!) {
          const g = gap(rects[ri]!, rects[rj]!);
          if (!best || g < best.gap) {
            const [pa, pb] = closestPoints(rects[ri]!, rects[rj]!);
            best = { a: i, b: j, gap: g, pa, pb };
          }
        }
      }
      if (best && best.gap < LANDMARK_RULES.ferrySpan + 2 * distance) edges.push(best);
    }
  }
  edges.sort((x, y) => x.gap - y.gap || x.a - y.a || x.b - y.b);

  const parent = groups.map((_, i) => i);
  const find = (i: number): number => {
    while (parent[i] !== i) {
      parent[i] = parent[parent[i]!]!;
      i = parent[i]!;
    }
    return i;
  };
  const links: IslandLink[] = [];
  for (const e of edges) {
    const ra = find(e.a);
    const rb = find(e.b);
    if (ra === rb) continue;
    parent[ra] = rb;
    const link = crossing(e.pa, e.pb, rects, amplitude, field);
    if (link) links.push(link);
  }
  return links;
}

/**
 * Walks the straight line between two coasts. One clean run of water becomes a
 * bridge when short and a ferry route when long.
 */
export function crossing(
  a: Point,
  b: Point,
  rects: readonly Rect[],
  amplitude: number,
  field: FieldSampler,
): IslandLink | undefined {
  const dx = b.x - a.x;
  const dy = b.y - a.y;
  const length = Math.hypot(dx, dy);
  if (length <= 0) return undefined;
  const n = Math.floor(length / 3) + 1;
  const samples = Array.from({ length: n + 1 }, (_, i) => {
    const p = { x: a.x + (dx * i) / n, y: a.y + (dy * i) / n };
    return { p, f: field(p) };
  });
  // Exactly one run of water, so the line never crosses a third island.
  const runs: [number, number][] = [];
  let start: number | undefined;
  samples.forEach((s, i) => {
    if (s.f > 0) start ??= i;
    else if (start !== undefined) {
      runs.push([start, i - 1]);
      start = undefined;
    }
  });
  if (start !== undefined) runs.push([start, samples.length - 1]);
  if (runs.length !== 1) return undefined;
  const [i0, i1] = runs[0]!;
  if (i0 <= 0 || i1 >= samples.length - 1) return undefined;
  const water = ((i1 - i0) * length) / n;
  const heading = Math.atan2(dy, dx);

  if (water <= LANDMARK_RULES.bridgeSpan) {
    // Planks from sand to sand: past the noise on both ends, but never onto a label.
    const sand = (f: number) => f > -(amplitude + 8) && f > -20;
    let lo = i0;
    let hi = i1;
    while (lo > 0 && sand(samples[lo - 1]!.f)) lo--;
    while (hi < samples.length - 1 && sand(samples[hi + 1]!.f)) hi++;
    const p0 = samples[lo]!.p;
    const p1 = samples[hi]!.p;
    const pieces = Math.max(1, Math.ceil(dist(p0, p1) / 20));
    const spans: Landmark[] = [];
    for (let k = 0; k < pieces; k++) {
      const t = (k + 0.5) / pieces;
      const p = { x: p0.x + (p1.x - p0.x) * t, y: p0.y + (p1.y - p0.y) * t };
      if (distanceToRects(p, rects) <= LANDMARK_SIZE.bridge + 2) return undefined;
      spans.push({ kind: "bridge", ...p, heading, phase: k });
    }
    return { kind: "bridge", spans };
  }
  if (water > LANDMARK_RULES.ferrySpan) return undefined;
  // A ferry waits a little way out from each coast.
  const wait = amplitude + 18;
  const run = samples.slice(i0, i1 + 1);
  const from = run.find((s) => s.f > wait)?.p;
  const to = run.findLast((s) => s.f > wait)?.p;
  if (!from || !to || dist(from, to) <= 80) return undefined;
  return { kind: "ferry", route: { from, to } };
}

// MARK: - Age and clutter

const DAY = 86_400_000;

/** Moss on an island's sand: none for a month, full after a year. */
export function mossAmount(modified: number | undefined, now: number): number {
  if (modified === undefined) return 0;
  const days = (now - modified) / DAY;
  return Math.min(Math.max((days - 30) / 335, 0), 1);
}

/** One island's moss for the composite pass. */
export interface MossSource {
  cx: number;
  cy: number;
  hw: number;
  hh: number;
  amount: number;
}

/** The mossiest items, at most `limit`. */
export function mossSources(items: readonly LandmarkItem[], now: number, limit = 48): MossSource[] {
  return items
    .flatMap((it) => {
      const amount = mossAmount(it.modified, now);
      if (amount <= 0.01) return [];
      const c = center(it.bounds);
      return [{ cx: c.x, cy: c.y, hw: it.bounds.w / 2, hh: it.bounds.h / 2, amount }];
    })
    .toSorted((a, b) => b.amount - a.amount)
    .slice(0, limit);
}

/** Swell on open water: calm up to ten items, whitecaps by sixty. */
export function clutterSwell(itemCount: number): number {
  return Math.min(Math.max((itemCount - 10) / 50, 0), 1);
}
