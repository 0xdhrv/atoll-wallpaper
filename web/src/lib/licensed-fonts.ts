// Commercially licensed families in src/assets/fonts/licensed/. astro.config.mjs
// registers a family and Fonts.astro emits it, both from this list. Plain
// TypeScript (no `@/` imports) so the config can load it directly.
export const LICENSED_FONTS_DIR = "src/assets/fonts/licensed";

export const LICENSED_FONTS = [
  {
    name: "Berkeley Mono",
    cssVariable: "--font-berkeley-mono",
    files: ["berkeley-mono-regular.woff2", "berkeley-mono-regular-ext.woff2"],
  },
  {
    name: "Charli",
    cssVariable: "--font-charli",
    files: ["charli-xcx-handwriting.woff2", "charli-xcx-handwriting-ext.woff2"],
  },
] as const;

export type LicensedFont = (typeof LICENSED_FONTS)[number];

// A family counts only when every file is there: the Fonts API fails the build on
// a missing source, so a half-fetched family falls back instead.
export function availableLicensedFonts(has: (file: string) => boolean): LicensedFont[] {
  return LICENSED_FONTS.filter((font) => font.files.every((file) => has(file)));
}
