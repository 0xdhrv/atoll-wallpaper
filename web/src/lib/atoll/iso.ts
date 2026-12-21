// Isometric view. The ground is a world plane seen at the classic 2:1 angle:
// world (x, y) lands on screen at (x - y, (x + y) / 2), and something h points
// tall rises h points up the screen. Icons stay where Finder put them, so each
// island's footprint is built in world space under its icon, pushed down the
// screen by the cliff height so the island's top lands under the icon.

import {
  fieldValue,
  minimumDistance,
  type Point,
  type TerrainParams,
  type TerrainShape,
} from "./terrain";
import type { DecorationKind, GeneratorKind, VisitorKind } from "./themes";

export const toWorld = (p: Point): Point => ({ x: p.y + p.x / 2, y: p.y - p.x / 2 });
export const toScreen = (w: Point): Point => ({ x: w.x - w.y, y: (w.x + w.y) / 2 });

/** World tile edge, points: four pixel-art cells, or 16 pt when smooth. */
export const isoTile = (cell: number) => (cell > 0 ? cell * 4 : 16);

/** Heights snapped to whole pixel-art cells. Mirrors qh() in the shader. */
export const snapHeight = (v: number, cell: number) =>
  cell > 0.5 ? Math.max(cell, Math.floor(v / cell + 0.5) * cell) : v;

/**
 * Heights for the scene: island or cloud top, beach step, cloud thickness, and
 * the highest point anything reaches (free clouds float above the rest).
 */
export function isoHeights(height: number, cell: number, generator: GeneratorKind) {
  const top = snapHeight(height, cell);
  const unit = Math.max(cell, 2);
  const slab = snapHeight(Math.max(height * 0.4, 2 * unit), cell);
  return {
    top,
    beach: snapHeight(height * 0.4, cell),
    slab,
    maxH: generator === "canopy" ? top + slab + 5 * unit : top,
  };
}

/**
 * A screen-space icon shape as a world-space square around it. Islands and
 * clouds hold the whole rect once their top is raised by `top` points. A
 * clearing sits on the ground, but trees in front of it rise `top` points up
 * the screen, so its square also holds the rect pushed that far down.
 */
export function isoShape(s: TerrainShape, top: number, generator: GeneratorKind): TerrainShape {
  const raised = generator !== "clearing";
  const c = toWorld({ x: s.cx, y: s.cy + (raised ? top : top / 2) });
  const half = s.hh + s.hw / 2 + (raised ? 0 : top / 2);
  return { cx: c.x, cy: c.y, hw: half, hh: half, t: s.t };
}

/** Tile snapping moves a coast up to half a tile diagonal; keep labels dry anyway. */
export function isoParams(params: TerrainParams, tile: number): TerrainParams {
  const floor =
    minimumDistance(params.windingAmplitude, params.bands, params.pixelCell) + tile * Math.SQRT1_2;
  return { ...params, distance: Math.max(params.distance, floor) };
}

/** Coast distance in world points for a point on the water, given on screen. */
export function isoGround(p: Point, shapes: readonly TerrainShape[], params: TerrainParams) {
  return fieldValue(toWorld(p), shapes, params);
}

/**
 * What a screen point sits on: negative on an island top (distance inside its
 * coast), otherwise the distance to the nearest cliff, footprint swept up the
 * screen by the cliff height. Visitors and scenery use it to stay clear.
 */
export function isoSurface(
  p: Point,
  shapes: readonly TerrainShape[],
  params: TerrainParams,
  top: number,
  generator: GeneratorKind = "shore",
): number {
  // In a clearing everything walks on the ground; trees are what's outside.
  if (generator === "clearing") return isoGround(p, shapes, params);
  const onTop = isoGround({ x: p.x, y: p.y + top }, shapes, params);
  if (onTop <= 0) return onTop;
  let d = onTop;
  for (const y of [0, top * 0.25, top * 0.5, top * 0.75]) {
    d = Math.min(d, isoGround({ x: p.x, y: p.y + y }, shapes, params));
  }
  return d;
}

/** Model heights in points, for the sprite kinds that have an isometric model. */
export const ISO_MODEL_HEIGHT: Partial<Record<VisitorKind | DecorationKind, number>> = {
  kiteFlier: 36,
  birds: 36,
  butterflies: 14,
  leaves: 24,
  petals: 24,
  tumbleweed: 11,
  cat: 13,
  flower: 8,
  cactus: 18,
  yarn: 10,
  pawPrints: 1,
  kayak: 12,
  duck: 9,
  sailboat: 25,
  seal: 8,
  koi: 2,
  turtle: 5,
  rock: 9,
  lilyPad: 4,
  iceberg: 12,
  coral: 6,
  palm: 22,
  reed: 13,
};

/** A screen heading as the matching heading on the world plane. */
export function worldHeading(screenHeading: number): number {
  const w = toWorld({ x: Math.cos(screenHeading), y: Math.sin(screenHeading) });
  return Math.atan2(w.y, w.x);
}

/** Integer cell hash; the same bits as hash21() in the shader. */
export function hash21(x: number, y: number): number {
  let h = (Math.imul(Math.floor(x), 1597334677) ^ Math.imul(Math.floor(y), 3812015801)) >>> 0;
  h = Math.imul(h ^ (h >>> 16), 2246822519) >>> 0;
  h = Math.imul(h ^ (h >>> 13), 3266489917) >>> 0;
  return ((h ^ (h >>> 16)) >>> 0) / 4294967296;
}

/**
 * Height of the trees or dunes under a ground point outside a clearing, so
 * scenery and visitors out there stand on top. Mirrors spanOf() in the shader,
 * from the coast distance before noise.
 */
export function clearingHeight(
  p: Point,
  field: number,
  geometry: { tile: number; top: number; origin: readonly [number, number]; cell: number },
  dunes: boolean,
): number {
  if (field <= 0) return 0;
  const { tile, top, origin, cell } = geometry;
  const w = toWorld(p);
  const cx = Math.floor((w.x - origin[0]) / tile);
  const cy = Math.floor((w.y - origin[1]) / tile);
  if (dunes) {
    const x = origin[0] + (cx + 0.5) * tile;
    const y = origin[1] + (cy + 0.5) * tile;
    const roll = 0.5 + 0.5 * Math.sin(x / 41 + 1.3) * Math.sin(y / 33 + 0.7);
    const ramp = Math.min(1, Math.max(0.35, field / (3 * tile)));
    return snapHeight(top * (0.45 + 0.55 * roll) * ramp, cell);
  }
  return snapHeight(top * (hash21(cx + 57, cy + 3) > 0.5 ? 1 : 0.75), cell);
}
