import { describe, expect, it } from "vite-plus/test";

import { TerrainAnimator } from "./animator";
import { contrastRatio, hexToRGB, lighting, paletteForLighting, rgbToHex, WHITE } from "./color";
import { cleanUp, iconRects, initialItems } from "./desktop";
import {
  DEFAULT_SETTINGS,
  fieldValue,
  islandGroups,
  minimumDistance,
  shapeFromRect,
  terrainParams,
} from "./terrain";
import { THEMES, themeById } from "./themes";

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
    expect(params.distance).toBe(minimumDistance(params.windingAmplitude, beach.bands, 4));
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
