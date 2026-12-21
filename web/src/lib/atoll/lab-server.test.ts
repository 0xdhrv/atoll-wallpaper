import { describe, expect, it } from "vite-plus/test";

import { themeJSON } from "./lab";
import { validateSave, whiteContrast } from "./lab-server";
import { themeById } from "./themes";

const config = { seed: 7 };

describe("validateSave", () => {
  it("accepts a legible theme", () => {
    expect(validateSave({ themeFile: themeJSON(themeById("beach")), config })).toBeNull();
  });

  it("refuses bad ids, pale plates and missing seeds", () => {
    const beach = themeById("beach");
    expect(validateSave({ themeFile: themeJSON({ ...beach, id: "../x" }), config })).toMatch(/id/);
    const pale = { ...beach, palette: { ...beach.palette, plate: "#EEEEEE" } };
    expect(validateSave({ themeFile: themeJSON(pale), config })).toMatch(/4\.5/);
    expect(validateSave({ themeFile: themeJSON(beach), config: {} })).toMatch(/seed/);
    expect(validateSave({ themeFile: "{", config })).toMatch(/JSON/);
  });

  it("matches the WCAG ratio", () => {
    expect(whiteContrast("#000000")).toBeCloseTo(21, 5);
    expect(whiteContrast("#FFFFFF")).toBeCloseTo(1, 5);
  });
});
