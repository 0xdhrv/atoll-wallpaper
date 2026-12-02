// @ts-check
import { existsSync } from "node:fs";

import cloudflare from "@astrojs/cloudflare";
import react from "@astrojs/react";
import sitemap from "@astrojs/sitemap";
import tailwindcss from "@tailwindcss/vite";
import { defineConfig, envField, fontProviders } from "astro/config";

import {
  availableLicensedFonts,
  LICENSED_FONTS,
  LICENSED_FONTS_DIR,
} from "./src/lib/licensed-fonts.ts";

/** @typedef {import("./src/lib/licensed-fonts.ts").LicensedFont} LicensedFont */

const FONTS = "./src/assets/fonts";

// Unicode ranges come from site-26's scripts/optimize-fonts.py. Each core holds
// ASCII, curly quotes, dashes and the ellipsis; each extended file holds the rest
// of Latin-1, Latin Extended-A and the symbols the site draws, so a page fetches
// it only when it renders one of those characters.
/**
 * @param {string} list
 * @returns {[string, ...string[]]}
 */
const ranges = (list) => {
  const [first = "", ...rest] = list.split(/,\s*/);
  return [first, ...rest];
};

/** @typedef {ReturnType<typeof fontProviders.local>} LocalProvider */
/** @type {NonNullable<import("astro").AstroUserConfig<never, never, LocalProvider[]>["fonts"]>} */
const fonts = [
  // Upright only; the preloaded core. global.css layers "Inter Ext" over it as --font-inter.
  {
    provider: fontProviders.local(),
    name: "Inter",
    cssVariable: "--font-inter-core",
    fallbacks: ["sans-serif"],
    // The computed metrics for this subset come out at a 2254% size-adjust, which draws the
    // fallback twenty times too big. A plain sans-serif shifts a little instead.
    optimizedFallbacks: false,
    options: {
      variants: [
        {
          src: [`${FONTS}/inter-web.woff2`],
          weight: "400 700",
          style: "normal",
          display: "swap",
          unicodeRange: ranges(
            "U+0020-007E, U+00A0, U+00A9, U+00B7, U+00BD, U+00D7, U+00E9, U+2009, U+2013-2014, U+2018-2019, U+201C-201D, U+2026, U+2191, U+2193, U+2318",
          ),
        },
      ],
    },
  },
  // Lists only characters the core lacks, so it goes first in the stack and needs no fallback.
  {
    provider: fontProviders.local(),
    name: "Inter Ext",
    cssVariable: "--font-inter-ext",
    fallbacks: [],
    optimizedFallbacks: false,
    options: {
      variants: [
        {
          src: [`${FONTS}/inter-web-ext.woff2`],
          weight: "400 700",
          style: "normal",
          display: "swap",
          unicodeRange: ranges(
            "U+00A1-00A8, U+00AA-00AC, U+00AE-00B6, U+00B8-00BC, U+00BE-00D6, U+00D8-00E8, U+00EA-0148, U+014A-017F",
          ),
        },
      ],
    },
  },
  // The serif for quotes and display lines, fixed at 500. global.css declares its
  // fallback face, since a generated one would size from the fixed weight's wider letters.
  {
    provider: fontProviders.local(),
    name: "Cormorant Garamond",
    cssVariable: "--font-cormorant",
    fallbacks: ["Cormorant Fallback", "Georgia", "serif"],
    optimizedFallbacks: false,
    options: {
      variants: [
        {
          src: [`${FONTS}/cormorant-garamond-web.woff2`],
          weight: "300 700",
          style: "normal",
          display: "swap",
          unicodeRange: ranges(
            "U+0020-007E, U+00A0, U+0301, U+0303-0304, U+0308, U+2013-2014, U+2018-2019, U+201C-201D, U+2026",
          ),
        },
        {
          src: [`${FONTS}/cormorant-garamond-web-ext.woff2`],
          weight: "300 700",
          style: "normal",
          display: "swap",
          unicodeRange: ranges(
            "U+00A1-00B4, U+00B6-00FF, U+0131, U+0152-0153, U+2009, U+2191, U+2193",
          ),
        },
      ],
    },
  },
  // Geist Pixel (OFL, from Google Fonts) for display lines. One weight, so headings
  // set at 400; font-synthesis is off, so nothing fakes a bolder cut. Ranges are
  // Google's latin and latin-ext splits.
  {
    provider: fontProviders.local(),
    name: "Geist Pixel",
    cssVariable: "--font-geist-pixel",
    fallbacks: ["ui-monospace", "monospace"],
    options: {
      variants: [
        {
          src: [`${FONTS}/geist-pixel/geist-pixel-latin.woff2`],
          weight: 400,
          style: "normal",
          display: "swap",
          unicodeRange: ranges(
            "U+0000-00FF, U+0131, U+0152-0153, U+02BB-02BC, U+02C6, U+02DA, U+02DC, U+0304, U+0308, U+0329, U+2000-206F, U+20AC, U+2122, U+2191, U+2193, U+2212, U+2215, U+FEFF, U+FFFD",
          ),
        },
        {
          src: [`${FONTS}/geist-pixel/geist-pixel-latin-ext.woff2`],
          weight: 400,
          style: "normal",
          display: "swap",
          unicodeRange: ranges(
            "U+0100-02BA, U+02BD-02C5, U+02C7-02CC, U+02CE-02D7, U+02DD-02FF, U+1D00-1DBF, U+1E00-1E9F, U+1EF2-1EFF, U+2020, U+20A0-20AB, U+20AD-20C4, U+2113, U+2C60-2C7F, U+A720-A7FF",
          ),
        },
      ],
    },
  },
];

// Berkeley Mono and the handwriting font are commercially licensed. A family
// registers only when all its files are present, so a project can delete them and
// the global.css stacks fall through to ui-monospace and cursive. See README "Fonts".
/** @type {Record<LicensedFont["cssVariable"], { fallbacks: string[], ranges: [string, string] }>} */
const licensedSpecs = {
  "--font-berkeley-mono": {
    fallbacks: ["ui-monospace", "monospace"],
    ranges: [
      "U+0020-007E, U+00A0, U+0302, U+0306, U+2013-2014, U+2018-2019, U+201C-201D, U+2026",
      "U+00A1-00A9, U+00AB-00AC, U+00AE, U+00B0-00B1, U+00B4-00B8, U+00BA-00BB, U+00BF-0107, U+010A-0113, U+0116-011B, U+011E-0123, U+0126-012B, U+012E-0133, U+0136-0137, U+0139-013E, U+0141-0148, U+014C-014D, U+0150-015B, U+015E-0165, U+0168-016B, U+016E-017E, U+2191, U+2193, U+2500, U+2502, U+2514, U+251C",
    ],
  },
  "--font-charli": {
    fallbacks: ["cursive"],
    ranges: ["U+0020-005F, U+0061-007E", "U+00A3, U+00A5"],
  },
};

const licensed = availableLicensedFonts((file) => existsSync(`${LICENSED_FONTS_DIR}/${file}`));
for (const font of LICENSED_FONTS) {
  if (!licensed.includes(font))
    console.warn(`[fonts] ${font.name} files missing; using fallbacks.`);
}
for (const { name, cssVariable, files } of licensed) {
  const {
    fallbacks,
    ranges: [coreRange, extRange],
  } = licensedSpecs[cssVariable];
  /**
   * @param {string} file
   * @param {string} range
   */
  const variant = (file, range) => ({
    src: /** @type {[string]} */ ([`./${LICENSED_FONTS_DIR}/${file}`]),
    weight: 400,
    style: /** @type {const} */ ("normal"),
    display: /** @type {const} */ ("swap"),
    unicodeRange: ranges(range),
  });
  fonts.push({
    provider: fontProviders.local(),
    name,
    cssVariable,
    fallbacks,
    options: { variants: [variant(files[0], coreRange), variant(files[1], extRange)] },
  });
}

// The production origin: canonical URLs, Open Graph, the sitemap and robots.txt
// are built from it. `pnpm run init` sets it.
const SITE = "https://atoll.dhrv.pw";

// https://astro.build/config
export default defineConfig({
  site: SITE,
  // Vitest runs in Node; the adapter's workerd Vite plugin can't host its runner.
  ...(process.env.VITEST ? {} : { adapter: cloudflare() }),
  // /og is the page the social card is rendered from, not a page for people.
  integrations: [react(), sitemap({ filter: (page) => !new URL(page).pathname.startsWith("/og") })],
  // A per-page <meta> CSP with hashes for every script and style Astro emits.
  // frame-ancestors can't go in a <meta>, so it's a header (src/lib/security-headers.ts).
  security: {
    csp: {
      directives: [
        "default-src 'self'",
        "img-src 'self' data:",
        "font-src 'self'",
        "connect-src 'self'",
        "object-src 'none'",
        "base-uri 'self'",
        "form-action 'self'",
      ],
      // ui-sdk positions slider thumbs with style attributes in server markup, so
      // style-src-attr allows them; <style> elements stay hash-locked.
      styleDirective: {
        resources: [
          { resource: "'self'", kind: "element" },
          { resource: "'unsafe-inline'", kind: "attribute" },
        ],
      },
    },
  },
  vite: {
    plugins: [tailwindcss()],
  },
  fonts,
  env: {
    schema: {
      SITE_NAME: envField.string({ context: "client", access: "public", default: "Atoll" }),
    },
  },
});
