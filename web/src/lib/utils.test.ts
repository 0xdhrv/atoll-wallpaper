import { describe, expect, it } from "vite-plus/test";

import { cn } from "@/lib/utils";

describe("cn", () => {
  it("drops falsy values and lets later classes win", () => {
    expect(cn("px-2 text-sm", false, undefined, "px-4")).toBe("text-sm px-4");
  });
});
