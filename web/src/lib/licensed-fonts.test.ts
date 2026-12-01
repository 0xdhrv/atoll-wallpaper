import { describe, expect, it } from "vite-plus/test";

import { availableLicensedFonts, LICENSED_FONTS } from "@/lib/licensed-fonts";

describe("availableLicensedFonts", () => {
  it("includes a family only when all its files exist", () => {
    const [mono, charli] = LICENSED_FONTS;
    const present = new Set<string>([...mono.files, charli.files[0]]);

    expect(availableLicensedFonts((file) => present.has(file))).toEqual([mono]);
  });

  it("returns nothing without files", () => {
    expect(availableLicensedFonts(() => false)).toEqual([]);
  });
});
