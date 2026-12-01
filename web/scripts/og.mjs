// Renders the social card from /og to public/og.png with headless Chrome. Run the
// dev server first (`vp run dev`), then: pnpm run og [url]
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const url = process.argv[2] ?? "http://localhost:4321/og";
const out = fileURLToPath(new URL("../public/og.png", import.meta.url));

const chrome = [
  process.env.CHROME_PATH,
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  "/usr/bin/google-chrome",
  "/usr/bin/chromium",
].find((path) => path && existsSync(path));
if (!chrome) {
  console.error("✗ Chrome not found. Set CHROME_PATH to a Chrome or Chromium binary.");
  process.exit(1);
}

// A throwaway profile, so the render never touches anyone's real Chrome profile.
const profile = mkdtempSync(join(tmpdir(), "atoll-og-"));
try {
  execFileSync(
    chrome,
    [
      `--user-data-dir=${profile}`,
      "--no-first-run",
      "--no-default-browser-check",
      "--headless=new",
      "--hide-scrollbars",
      "--force-device-scale-factor=1",
      "--window-size=1200,630",
      // Software WebGL, so the wallpaper renders without a GPU.
      "--use-angle=swiftshader",
      "--enable-unsafe-swiftshader",
      // Time for hydration, the first frame and the canvas fade-in.
      "--virtual-time-budget=8000",
      `--screenshot=${out}`,
      url,
    ],
    { stdio: ["ignore", "ignore", "pipe"] },
  );
} finally {
  rmSync(profile, { recursive: true, force: true });
}
console.log(`✓ ${out}`);
