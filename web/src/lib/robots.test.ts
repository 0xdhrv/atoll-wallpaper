import { describe, expect, it } from "vite-plus/test";

import { robotsTxt } from "@/lib/robots";

describe("robotsTxt", () => {
  it("points at the sitemap on the site's origin", () => {
    expect(robotsTxt(new URL("https://example.com"))).toBe(
      "User-agent: *\nAllow: /\n\nSitemap: https://example.com/sitemap-index.xml\n",
    );
  });

  it("leaves the sitemap out without a site", () => {
    expect(robotsTxt(undefined)).toBe("User-agent: *\nAllow: /\n");
  });
});
