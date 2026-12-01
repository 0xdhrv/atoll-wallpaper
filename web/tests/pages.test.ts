import { getContainerRenderer } from "@astrojs/react/container-renderer";
import { experimental_AstroContainer as AstroContainer } from "astro/container";
import { loadRenderers } from "astro:container";
import { SITE_NAME } from "astro:env/client";
import { beforeAll, describe, expect, it } from "vite-plus/test";

import { THEME_STORAGE_KEY } from "@/lib/theme";
import NotFound from "@/pages/404.astro";
import Index from "@/pages/index.astro";

let container: AstroContainer;

beforeAll(async () => {
  const renderers = await loadRenderers([getContainerRenderer()]);
  container = await AstroContainer.create({ renderers });
});

describe("index page", () => {
  it("renders the shared layout", async () => {
    const html = await container.renderToString(Index, {
      request: new Request("https://templ.example.com/"),
    });

    expect(html).toContain(
      `<title>${SITE_NAME} · Live wallpaper drawn from your desktop icons</title>`,
    );
    expect(html).toContain('name="twitter:card" content="summary_large_image"');
    expect(html).toContain('type="application/ld+json"');
    expect(html).toContain('href="#main-content"');
    expect(html).toMatch(/<main id="main-content"/);
    expect(html).toMatch(/<header[^>]*>/);
    expect(html).toContain('property="og:title"');
    expect(html).toContain('property="og:image"');
    expect(html).toContain("<astro-island");
  });

  it("reads the stored theme under the key ThemeToggle writes", async () => {
    const html = await container.renderToString(Index);

    expect(html).toContain(`storageKey = ${JSON.stringify(THEME_STORAGE_KEY)}`);
  });
});

describe("404 page", () => {
  it("is kept out of search results", async () => {
    const html = await container.renderToString(NotFound);

    expect(html).toContain(`<title>Not found · ${SITE_NAME}</title>`);
    expect(html).toContain('<meta name="robots" content="noindex">');
    expect(html).not.toContain('rel="canonical"');
  });
});
