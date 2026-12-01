import type { APIContext } from "astro";
import { SITE_NAME } from "astro:env/client";
import { describe, expect, it } from "vite-plus/test";

import { GET, prerender } from "@/pages/api/health";

describe("GET /api/health", () => {
  it("renders on request", () => {
    expect(prerender).toBe(false);
  });

  it("returns an uncached JSON payload", async () => {
    const context = { request: new Request("http://localhost/api/health") } as APIContext;
    const response = await GET(context);

    expect(response.status).toBe(200);
    expect(response.headers.get("content-type")).toContain("application/json");
    expect(response.headers.get("cache-control")).toBe("no-store");
    expect(await response.json()).toEqual({ status: "ok", name: SITE_NAME });
  });
});
