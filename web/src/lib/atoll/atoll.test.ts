import { describe, expect, it } from "vite-plus/test";

import { TerrainAnimator } from "./animator";
import { contrastRatio, hexToRGB, lighting, paletteForLighting, rgbToHex, WHITE } from "./color";
import { cleanUp, iconRects, initialItems } from "./desktop";
import {
  aliasOriginalName,
  clutterSwell,
  FERRY_DWELL,
  ferryPosition,
  isScreenshot,
  LANDMARK_SIZE,
  mossAmount,
  mossSources,
  planDesktopFeatures,
  type LandmarkItem,
} from "./landmarks";
import {
  DEFAULT_SETTINGS,
  distanceToRects,
  fieldValue,
  islandGroups,
  minimumDistance,
  shapeFromRect,
  terrainParams,
} from "./terrain";
import { THEMES, themeById } from "./themes";
import { RULES } from "./visitors";

const measure = (text: string) => text.length * 6.5;

describe("themes", () => {
  it("keeps the menu order: priority, then name", () => {
    expect(THEMES.slice(0, 2).map((t) => t.id)).toEqual(["beach", "meadow"]);
  });

  it("refuses nothing: every plate passes 4.5:1 against white, at every hour", () => {
    for (const theme of THEMES) {
      for (let m = 0; m < 1440; m += 30) {
        const plate = paletteForLighting(theme, lighting(m, 335)).plate;
        expect(contrastRatio(plate, WHITE), `${theme.id} at ${m}`).toBeGreaterThanOrEqual(4.5);
      }
    }
  });

  it("round-trips hex colours", () => {
    expect(rgbToHex(hexToRGB("#1FA2B5"))).toBe("#1FA2B5");
  });
});

describe("terrain", () => {
  it("never lets the coast come closer than the plate needs", () => {
    const beach = themeById("beach");
    const params = terrainParams(beach, { ...DEFAULT_SETTINGS, distance: 32 }, 7);
    expect(params.distance).toBe(
      minimumDistance(params.windingAmplitude, beach.bands, params.pixelCell),
    );
    expect(params.distance).toBeGreaterThan(32);
  });

  it("puts land under an icon and water far away", () => {
    const params = terrainParams(themeById("beach"), DEFAULT_SETTINGS, 1);
    const shapes = [shapeFromRect({ x: 100, y: 100, w: 64, h: 84 })];
    expect(fieldValue({ x: 132, y: 142 }, shapes, params)).toBeLessThan(params.bands.plate);
    expect(fieldValue({ x: 600, y: 600 }, shapes, params)).toBeGreaterThan(100);
  });

  it("joins icons within twice the coast distance", () => {
    const a = { x: 0, y: 0, w: 64, h: 84 };
    const b = { x: 120, y: 0, w: 64, h: 84 };
    const c = { x: 600, y: 0, w: 64, h: 84 };
    expect(islandGroups([a, b, c], 88)).toEqual([[0, 1], [2]]);
  });
});

describe("animator", () => {
  it("slides short moves and sinks long ones", () => {
    const anim = new TerrainAnimator(120);
    const rect = { x: 0, y: 0, w: 64, h: 84 };
    anim.setTarget([{ id: "a", rect }], 0, false);
    anim.setTarget([{ id: "a", rect: { ...rect, x: 50 } }], 10, true);
    expect(anim.shapes(10.3)).toHaveLength(1);
    anim.setTarget([{ id: "a", rect: { ...rect, x: 500 } }], 20, true);
    // The old island sinks while the new one grows.
    expect(anim.shapes(20.3)).toHaveLength(2);
    anim.prune(21);
    expect(anim.settledRects).toEqual([{ ...rect, x: 500 }]);
  });
});

describe("desktop", () => {
  it("wraps long names onto two lines, capped at 144 pt", () => {
    const r = iconRects({ id: "x", name: "a".repeat(60), kind: "doc", x: 200, y: 200 }, measure);
    expect(r.lines).toBe(2);
    expect(r.label.w).toBe(144);
  });

  it("cleans up into one column from the top right", () => {
    const items = cleanUp(initialItems(1100, 700), 1100, 700);
    expect(new Set(items.map((item) => item.x)).size).toBeLessThanOrEqual(2);
    expect(Math.max(...items.map((item) => item.x))).toBe(1100 - 70);
  });
});

/** A folder on its own at `x`, for the bridge and ferry test. */
const box = (id: string, x: number): LandmarkItem => ({
  id,
  kind: "folder",
  name: id,
  bounds: { x, y: 400, w: 80, h: 90 },
});

describe("desktop details", () => {
  const NOW = Date.UTC(2026, 11, 18, 12);
  const DAY = 86_400_000;
  const W = 1100;
  const H = 690;

  /** The hero desktop as the planner sees it, with the field it plans against. */
  function hero() {
    const items: LandmarkItem[] = initialItems(W, H, NOW).map((item) => ({
      id: item.id,
      kind: item.kind,
      name: item.name,
      modified: item.modified,
      bounds: iconRects(item, measure).bounds,
    }));
    const params = terrainParams(themeById("beach"), DEFAULT_SETTINGS, items.length);
    const shapes = items.map((item) => shapeFromRect(item.bounds));
    const field = (p: { x: number; y: number }) => fieldValue(p, shapes, params);
    const plan = () =>
      planDesktopFeatures(
        items,
        { w: W, h: H },
        params.distance,
        params.windingAmplitude,
        field,
        NOW,
      );
    return { items, params, field, plan };
  }

  it("gives the hero every landmark: lighthouses, a volcano, stones, a bridge, a ferry and a bottle", () => {
    const { plan } = hero();
    const f = plan();
    const count = (kind: string) => f.landmarks.filter((l) => l.kind === kind).length;
    expect(count("lighthouse"), "one per app").toBe(2);
    expect(count("volcano"), "one per disk").toBe(1);
    expect(count("bottle"), "the fresh screenshot").toBe(1);
    expect(count("stone"), "the alias").toBeGreaterThan(0);
    expect(count("bridge")).toBeGreaterThan(0);
    expect(f.ferries).toHaveLength(1);
  });

  it("keeps landmarks in water whatever the coast noise draws, and clear of labels", () => {
    const { items, params, field, plan } = hero();
    const rects = items.map((item) => item.bounds);
    const landmarks = plan().landmarks;
    for (const l of landmarks.filter((x) => x.kind === "bridge")) {
      expect(distanceToRects(l, rects)).toBeGreaterThan(LANDMARK_SIZE.bridge);
    }
    for (const l of landmarks.filter((x) => x.kind !== "bridge")) {
      expect(field(l) - params.windingAmplitude).toBeGreaterThan(0);
      expect(distanceToRects(l, rects)).toBeGreaterThan(
        LANDMARK_SIZE[l.kind] + RULES.iconClearance,
      );
    }
  });

  it("plans the same scene for the same desktop", () => {
    const { plan } = hero();
    expect(plan()).toEqual(plan());
  });

  it("bridges close islands and sends a ferry between far ones", () => {
    const params = terrainParams(themeById("beach"), DEFAULT_SETTINGS, 3);
    const items = [box("a", 100), box("b", 380), box("c", 1100)];
    const shapes = items.map((item) => shapeFromRect(item.bounds));
    const f = planDesktopFeatures(
      items,
      { w: 1400, h: 900 },
      params.distance,
      params.windingAmplitude,
      (p) => fieldValue(p, shapes, params),
      NOW,
    );
    const bridges = f.landmarks.filter((l) => l.kind === "bridge");
    expect(bridges.length).toBeGreaterThan(0);
    expect(bridges.every((b) => b.x > 180 && b.x < 380)).toBe(true);
    expect(f.ferries).toHaveLength(1);
    expect(f.ferries[0]!.from.x).toBeGreaterThan(460);
    expect(f.ferries[0]!.to.x).toBeLessThan(1100);
  });

  it("waits at each end of a crossing, then turns around", () => {
    const route = { from: { x: 0, y: 0 }, to: { x: 140, y: 0 }, offset: 0 };
    expect(ferryPosition(route, 1)).toMatchObject({ x: 0, heading: 0 });
    const across = FERRY_DWELL + 140 / 14;
    expect(ferryPosition(route, across + 1)).toMatchObject({ x: 140, heading: Math.PI });
    expect(ferryPosition(route, FERRY_DWELL + 5).x).toBeCloseTo(70);
  });

  it("grows moss on files older than a month, fully after a year", () => {
    expect(mossAmount(undefined, NOW)).toBe(0);
    expect(mossAmount(NOW - 20 * DAY, NOW)).toBe(0);
    expect(mossAmount(NOW - 400 * DAY, NOW)).toBe(1);
    const { items } = hero();
    expect(mossSources(items, NOW).map((m) => m.amount)).toEqual([1, 1]);
  });

  it("raises a swell only once the desktop is crowded", () => {
    expect(clutterSwell(10)).toBe(0);
    expect(clutterSwell(35)).toBeCloseTo(0.5);
    expect(clutterSwell(200)).toBe(1);
  });

  it("knows screenshots and aliases by name", () => {
    expect(isScreenshot("Screenshot 2026-11-30 at 09.41.12.png")).toBe(true);
    expect(isScreenshot("CleanShot 2026-12-01.png")).toBe(true);
    expect(isScreenshot("moodboard.png")).toBe(false);
    expect(aliasOriginalName("Projects alias")).toBe("Projects");
    expect(aliasOriginalName("alias")).toBeUndefined();
  });
});
