import { readFileSync } from "node:fs";

import { describe, expect, it } from "vite-plus/test";

import { SECURITY_HEADERS, withSecurityHeaders } from "@/lib/security-headers";

// The `/*` block of public/_headers as name → value.
function staticHeaders(): Record<string, string> {
  const text = readFileSync("public/_headers", "utf8");
  const block = text.split(/^\/\*\s*$/m)[1]?.split(/^\S/m)[0] ?? "";
  return Object.fromEntries(
    block
      .split("\n")
      .map((line) => line.trim())
      .filter(Boolean)
      .map((line) => {
        const at = line.indexOf(":");
        return [line.slice(0, at), line.slice(at + 1).trim()];
      }),
  );
}

describe("SECURITY_HEADERS", () => {
  it("matches the static assets' public/_headers", () => {
    expect(staticHeaders()).toEqual(SECURITY_HEADERS);
  });
});

describe("withSecurityHeaders", () => {
  it("adds every header", () => {
    const response = withSecurityHeaders(new Response("ok"));
    for (const [name, value] of Object.entries(SECURITY_HEADERS)) {
      expect(response.headers.get(name)).toBe(value);
    }
  });

  it("keeps headers a route already set", () => {
    const response = withSecurityHeaders(
      new Response("ok", { headers: { "Referrer-Policy": "no-referrer" } }),
    );
    expect(response.headers.get("referrer-policy")).toBe("no-referrer");
  });
});
