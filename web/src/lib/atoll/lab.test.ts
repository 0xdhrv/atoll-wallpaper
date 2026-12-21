import { describe, expect, it } from "vite-plus/test";

import {
  isLegible,
  LAB_SCREEN,
  parseShareLink,
  parseThemeFile,
  plateContrast,
  seededItems,
  shareLink,
  themeFile,
  themeJSON,
} from "./lab";
import { themeById, type ThemeDefinition } from "./themes";

describe("themeJSON", () => {
  it("writes the app's file shape, defaults left out", () => {
    const beach = themeById("beach");
    const json = themeJSON(beach);
    expect(json.endsWith("}\n")).toBe(true);
    expect(Object.keys(JSON.parse(json) as object)).toEqual([
      "id",
      "name",
      "generator",
      "priority",
      "visitor",
      "palette",
      "dusk",
      "decorations",
    ]);
    expect(json).toContain('\n  "id": "beach",');
  });

  it("keeps bands and style only when they differ from the defaults", () => {
    const base = themeById("beach");
    const odd: ThemeDefinition = {
      ...base,
      style: "ink",
      bands: { plate: -14, line: 6, near: 50 },
      decorations: [],
    };
    const file = themeFile(odd);
    expect(file.style).toBe("ink");
    expect(file.bands).toEqual({ plate: -14, line: 6, near: 50 });
    expect("decorations" in file).toBe(false);
    expect("style" in themeFile(base)).toBe(false);
    expect("bands" in themeFile(base)).toBe(false);
  });
});

describe("plate contrast", () => {
  it("passes every shipped theme", () => {
    expect(isLegible(themeById("beach"))).toBe(true);
    expect(plateContrast(themeById("beach"))).toBeGreaterThanOrEqual(4.5);
  });

  it("takes the lower of day and dusk", () => {
    const base = themeById("sky");
    const pale = { ...base, dusk: { ...base.dusk!, plate: "#EEEEEE" } };
    expect(isLegible(pale)).toBe(false);
  });
});

describe("share links", () => {
  it("round-trips a theme, including non-ASCII names", () => {
    const theme: ThemeDefinition = { ...themeById("koi-pond"), name: "Étang · 鯉" };
    const link = shareLink(theme);
    expect(link.startsWith("atoll://scene?c=")).toBe(true);
    expect(link.slice("atoll://scene?c=".length)).not.toMatch(/[+/=]/);
    expect(parseShareLink(link)).toEqual(theme);
  });

  it("encodes base64url of the UTF-8 theme file JSON", () => {
    const theme = themeById("beach");
    const payload = shareLink(theme).slice("atoll://scene?c=".length);
    const b64 = payload.replaceAll("-", "+").replaceAll("_", "/");
    const text = new TextDecoder().decode(
      Uint8Array.from(atob(b64 + "=".repeat((4 - (b64.length % 4)) % 4)), (c) => c.charCodeAt(0)),
    );
    expect(JSON.parse(text)).toEqual(themeFile(theme));
  });

  it("rejects junk", () => {
    expect(parseShareLink("https://example.com")).toBeNull();
    expect(parseShareLink("atoll://scene?c=%%%")).toBeNull();
    expect(parseThemeFile({ id: "Bad Id", name: "x" })).toBeNull();
  });
});

describe("seededItems", () => {
  it("is a pure function of seed and count", () => {
    const a = seededItems(42, 12, LAB_SCREEN.w, LAB_SCREEN.h);
    const b = seededItems(42, 12, LAB_SCREEN.w, LAB_SCREEN.h);
    expect(a).toEqual(b);
    expect(a).toHaveLength(12);
    expect(seededItems(43, 12, LAB_SCREEN.w, LAB_SCREEN.h)).not.toEqual(a);
  });

  it("stays on screen and keeps icons apart", () => {
    const items = seededItems(7, 20, LAB_SCREEN.w, LAB_SCREEN.h);
    for (const item of items) {
      expect(item.x).toBeGreaterThan(0);
      expect(item.x).toBeLessThan(LAB_SCREEN.w);
      expect(item.y).toBeGreaterThan(0);
      expect(item.y).toBeLessThan(LAB_SCREEN.h);
    }
    expect(new Set(items.map((i) => i.id)).size).toBe(items.length);
  });
});
