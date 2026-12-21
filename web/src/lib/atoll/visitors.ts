// Ambient visitors and still scenery, ported from Atoll/Core/Visitors.swift.
// Positions are in points.

import { distanceToRects, mulberry32, type Point, type Rect } from "./terrain";
import type { DecorationKind, VisitorKind } from "./themes";

export interface Visitor {
  kind: VisitorKind;
  x: number;
  y: number;
  /** Radians, 0 = +x. */
  heading: number;
  /** Animation phase, seconds. */
  phase: number;
  resting?: boolean;
}

export interface Decoration {
  kind: DecorationKind;
  x: number;
  y: number;
  rotation: number;
  scale: number;
  phase: number;
}

export type FieldSampler = (p: Point) => number;

/** Points per second. */
export const VISITOR_SPEED: Record<VisitorKind, number> = {
  kayak: 18,
  kiteFlier: 12,
  duck: 10,
  birds: 30,
  sailboat: 14,
  petals: 8,
  seal: 10,
  koi: 9,
  butterflies: 14,
  leaves: 10,
  tumbleweed: 20,
  turtle: 6,
  cat: 11,
};

/** Half extent of the sprite quad, points. */
export const VISITOR_SPRITE: Record<VisitorKind, number> = {
  kayak: 42,
  kiteFlier: 44,
  duck: 24,
  birds: 26,
  sailboat: 38,
  petals: 24,
  seal: 30,
  koi: 22,
  butterflies: 26,
  leaves: 24,
  tumbleweed: 14,
  turtle: 18,
  cat: 34,
};

/** Shader switch index; matches the Metal shader. */
export const SPRITE_INDEX: Record<VisitorKind | DecorationKind, number> = {
  kayak: 0,
  kiteFlier: 1,
  duck: 2,
  birds: 3,
  sailboat: 4,
  petals: 5,
  seal: 6,
  koi: 7,
  butterflies: 8,
  leaves: 9,
  tumbleweed: 10,
  turtle: 11,
  cat: 12,
  rock: 16,
  lilyPad: 17,
  iceberg: 18,
  coral: 19,
  flower: 20,
  cactus: 21,
  palm: 22,
  reed: 23,
  yarn: 24,
  pawPrints: 25,
};

type Zone = "land" | "shallows" | "open";
const ZONE: Record<DecorationKind, Zone> = {
  palm: "land",
  reed: "shallows",
  coral: "shallows",
  lilyPad: "shallows",
  rock: "open",
  iceberg: "open",
  flower: "open",
  cactus: "open",
  yarn: "open",
  pawPrints: "open",
};

export const DECORATION_SIZE: Record<DecorationKind, number> = {
  rock: 10,
  lilyPad: 9,
  iceberg: 16,
  coral: 11,
  flower: 7,
  cactus: 11,
  palm: 16,
  reed: 9,
  yarn: 7,
  pawPrints: 10,
};

/** Upright scenery keeps its orientation; floating things turn freely. */
export const ROTATES: Record<DecorationKind, boolean> = {
  rock: true,
  lilyPad: true,
  iceberg: true,
  coral: true,
  flower: true,
  cactus: false,
  palm: false,
  reed: false,
  yarn: true,
  pawPrints: true,
};

export const RULES = {
  /** Visitors stay where the coast is at least this far away. */
  openWater: 40,
  /** Never closer than this to any icon rect. */
  iconClearance: 24,
  maxPerScreen: 2,
};

export interface Bounds {
  w: number;
  h: number;
}

function isAllowed(p: Point, rects: readonly Rect[], field: FieldSampler, margin = 0) {
  return (
    field(p) > RULES.openWater + margin && distanceToRects(p, rects) > RULES.iconClearance + margin
  );
}

export function spawnVisitors(
  kind: VisitorKind,
  count: number,
  bounds: Bounds,
  rects: readonly Rect[],
  field: FieldSampler,
  seed: number,
): Visitor[] {
  const rng = mulberry32(seed);
  const out: Visitor[] = [];
  for (
    let attempts = 0;
    out.length < Math.min(count, RULES.maxPerScreen) && attempts < 200;
    attempts++
  ) {
    const p = { x: rng() * bounds.w, y: rng() * bounds.h };
    if (!isAllowed(p, rects, field, 20)) continue;
    if (out.some((v) => Math.hypot(v.x - p.x, v.y - p.y) < 200)) continue;
    out.push({ kind, ...p, heading: rng() * Math.PI * 2, phase: 0 });
  }
  return out;
}

export function angleDelta(from: number, to: number): number {
  let d = (to - from) % (2 * Math.PI);
  if (d > Math.PI) d -= 2 * Math.PI;
  if (d < -Math.PI) d += 2 * Math.PI;
  return d;
}

/** One turn per frame for wander, cursor response and obstacle avoidance. */
export function stepVisitor(
  v: Visitor,
  dt: number,
  bounds: Bounds,
  rects: readonly Rect[],
  field: FieldSampler,
  rng: () => number,
  cursor: Point | null = null,
): Visitor {
  const n = { ...v, phase: v.phase + dt, resting: false };
  let goal = v.heading + (rng() - 0.5) * 0.3;
  let speed = VISITOR_SPEED[v.kind];
  let edgeRange = 48;
  if (cursor) {
    const dx = cursor.x - v.x;
    const dy = cursor.y - v.y;
    const d = Math.hypot(dx, dy);
    if (v.kind === "cat") {
      // Small pointer movements shouldn't restart a resting cat.
      n.resting = d <= (v.resting ? 36 : 30);
      if (n.resting) return n;
      const chase = Math.min(1, Math.max(0, (260 - d) / 40));
      goal += angleDelta(goal, Math.atan2(dy, dx)) * chase;
      speed *= Math.min(1, (d - 28) / 16);
      edgeRange -= 32 * chase;
    } else if (d > 0 && d < 90) {
      goal += angleDelta(goal, Math.atan2(-dy, -dx)) * (1 - d / 90);
    }
  }

  // Combine both edges in corners and steer before hitting the coast or an icon.
  // In tight channels the nearest wall must outweigh the far one.
  const pressure = (distance: number, range = edgeRange) =>
    Math.max(0, 1 - distance / range) * (1 + Math.max(0, 1 - distance / 8));
  let nx = pressure(v.x) - pressure(bounds.w - v.x);
  let ny = pressure(v.y) - pressure(bounds.h - v.y);
  const clearance = (p: Point) =>
    Math.min(field(p) - RULES.openWater, distanceToRects(p, rects) - RULES.iconClearance);
  const here = clearance(v);
  if (here < 60) {
    const gx = clearance({ x: v.x + 4, y: v.y }) - clearance({ x: v.x - 4, y: v.y });
    const gy = clearance({ x: v.x, y: v.y + 4 }) - clearance({ x: v.x, y: v.y - 4 });
    const length = Math.hypot(gx, gy);
    if (length > 0) {
      const weight = pressure(Math.max(0, here), 60) / length;
      nx += gx * weight;
      ny += gy * weight;
    }
  }

  // Narrow the safe headings toward the tangent, keeping the current side at ±π.
  const strength = Math.hypot(nx, ny);
  if (strength > 0) {
    const inward = Math.atan2(ny, nx);
    const limit = Math.PI * Math.max(0.15, 1 - 0.65 * strength);
    const offset = angleDelta(inward, goal);
    if (Math.abs(offset) > limit) {
      const side = Math.abs(offset) > 0.75 * Math.PI ? angleDelta(inward, v.heading) : offset;
      goal = inward + (side < 0 ? -limit : limit);
    }
  }
  const turn = angleDelta(v.heading, goal) * (1 - Math.exp(-4 * dt));
  const maxTurn = 3.5 * dt;
  n.heading += Math.max(-maxTurn, Math.min(maxTurn, turn));

  const step = speed * dt;
  const next = { x: v.x + Math.cos(n.heading) * step, y: v.y + Math.sin(n.heading) * step };
  // Play mode can leave a visitor inside the buffer. Let it work its way out.
  const canMove = (p: Point) =>
    p.x >= 0 && p.y >= 0 && p.x <= bounds.w && p.y <= bounds.h && clearance(p) > Math.min(0, here);
  if (canMove(next)) {
    n.x = next.x;
    n.y = next.y;
  } else if (next.x !== v.x && canMove({ x: next.x, y: v.y })) {
    // Keep the unblocked component while turning in a narrow passage.
    n.x = next.x;
  } else if (next.y !== v.y && canMove({ x: v.x, y: next.y })) {
    n.y = next.y;
  }
  return n;
}

/** Play mode: keys respond immediately; pointer turns ease into the target. */
export function steerVisitor(
  v: Visitor,
  steer: Point | null,
  dt: number,
  bounds: Bounds,
  rects: readonly Rect[],
  field: FieldSampler,
  target: Point | null = null,
): Visitor {
  const n = { ...v, phase: v.phase + dt, resting: false };
  let step = VISITOR_SPEED[n.kind] * 3 * dt;
  if (target) {
    const dx = target.x - v.x;
    const dy = target.y - v.y;
    const distance = Math.hypot(dx, dy);
    if (distance <= 6) return n;
    const goal = Math.atan2(dy, dx);
    n.heading += angleDelta(v.heading, goal) * (1 - Math.exp(-12 * dt));
    // Brake on approach and pivot in place instead of moving away on a reversal.
    step *= Math.min(1, distance / 18) * Math.max(0, Math.cos(goal - n.heading));
  } else {
    if (!steer || (steer.x === 0 && steer.y === 0)) return n;
    n.heading = Math.atan2(steer.y, steer.x);
  }
  const next = { x: n.x + Math.cos(n.heading) * step, y: n.y + Math.sin(n.heading) * step };
  const inside = next.x >= 0 && next.y >= 0 && next.x <= bounds.w && next.y <= bounds.h;
  if (inside && field(next) > 0 && distanceToRects(next, rects) > RULES.iconClearance) {
    n.x = next.x;
    n.y = next.y;
  }
  return n;
}

/**
 * Scatters still scenery into open space, deterministically from `seed`.
 * `field` is the coast distance before noise and `amplitude` its bound, so every
 * placement holds for any coast the noise can draw.
 */
export function placeDecorations(
  kinds: readonly DecorationKind[],
  count: number,
  bounds: Bounds,
  rects: readonly Rect[],
  field: FieldSampler,
  amplitude: number,
  seed: number,
): Decoration[] {
  if (kinds.length === 0 || count <= 0) return [];
  const rng = mulberry32(seed ^ 0xdec0);
  const out: Decoration[] = [];
  for (let attempts = 0; out.length < count && attempts < count * 60; attempts++) {
    const kind = kinds[Math.floor(rng() * kinds.length)]!;
    const p = { x: rng() * bounds.w, y: rng() * bounds.h };
    const f = field(p);
    const zone = ZONE[kind];
    const ok =
      zone === "land"
        ? f < -(16 + amplitude) && f > -70
        : zone === "shallows"
          ? f > 12 + amplitude && f < 60
          : f > 36 + amplitude;
    if (!ok || distanceToRects(p, rects) <= DECORATION_SIZE[kind] + RULES.iconClearance) continue;
    const spacing = 2.4 * DECORATION_SIZE[kind];
    if (out.some((d) => Math.hypot(d.x - p.x, d.y - p.y) < spacing)) continue;
    out.push({
      kind,
      ...p,
      rotation: rng() * Math.PI * 2,
      scale: 0.8 + rng() * 0.4,
      phase: rng() * 10,
    });
  }
  return out;
}
