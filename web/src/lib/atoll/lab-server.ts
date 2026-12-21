// Dev-only save endpoints for the Scene Lab, mounted on the Vite dev server by
// astro.config.mjs. Plain TypeScript with no `@/` or relative imports, so the
// config can load it directly. Production builds never include it.

import { mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import type { IncomingMessage, ServerResponse } from "node:http";
import { join, relative, resolve } from "node:path";

const THEME_ID = /^[a-z0-9-]+$/;
const HEX = /^#[0-9a-f]{6}$/i;

const lin = (c: number) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);

function luminance(hex: string): number {
  const v = Number.parseInt(hex.slice(1), 16);
  const r = ((v >> 16) & 0xff) / 255;
  const g = ((v >> 8) & 0xff) / 255;
  const b = (v & 0xff) / 255;
  return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
}

/** WCAG contrast of a plate against Finder's white labels. */
export const whiteContrast = (hex: string) => 1.05 / (luminance(hex) + 0.05);

export interface SaveRequest {
  /** The theme file text, as Atoll/Themes/*.json holds it. */
  themeFile: string;
  /** The whole lab config, seed included. */
  config: { seed: number } & Record<string, unknown>;
}

/** Why a save is refused, or null when it can go ahead. */
export function validateSave(body: unknown): string | null {
  if (typeof body !== "object" || body === null) return "Body must be an object.";
  const { themeFile, config } = body as Partial<SaveRequest>;
  if (typeof themeFile !== "string") return "themeFile must be a string.";
  if (typeof config !== "object" || config === null) return "config must be an object.";
  if (!Number.isInteger(config.seed)) return "config.seed must be an integer.";
  let theme: Record<string, unknown>;
  try {
    theme = JSON.parse(themeFile) as Record<string, unknown>;
  } catch {
    return "themeFile is not JSON.";
  }
  const id = theme["id"];
  if (typeof id !== "string" || !THEME_ID.test(id)) return "Theme id must match ^[a-z0-9-]+$.";
  const plates: unknown[] = [];
  for (const key of ["palette", "dusk"]) {
    const p = theme[key] as Record<string, unknown> | undefined;
    if (p) plates.push(p["plate"]);
  }
  if (plates.length === 0) return "Theme has no palette.";
  for (const plate of plates) {
    if (typeof plate !== "string" || !HEX.test(plate)) return "Plate colours must be #RRGGBB.";
    if (whiteContrast(plate) < 4.5) return `Plate ${plate} is below 4.5:1 against white labels.`;
  }
  return null;
}

interface Connect {
  use(fn: (req: IncomingMessage, res: ServerResponse, next: () => void) => void): void;
}

function readBody(req: IncomingMessage): Promise<string> {
  return new Promise((done, fail) => {
    let text = "";
    req.setEncoding("utf8");
    req.on("data", (chunk: string) => {
      text += chunk;
    });
    req.on("end", () => done(text));
    req.on("error", fail);
  });
}

function send(res: ServerResponse, status: number, body: unknown) {
  res.statusCode = status;
  res.setHeader("Content-Type", "application/json");
  res.setHeader("Cache-Control", "no-store");
  res.end(JSON.stringify(body));
}

/**
 * A Vite plugin serving `POST /api/lab/save` and `GET /api/lab/list` in dev.
 * `webRoot` is the web/ folder: themes go to ../Atoll/Themes, configs to lab/saved.
 */
export function labServer(webRoot: string) {
  const themesDir = resolve(webRoot, "../Atoll/Themes");
  const savedDir = resolve(webRoot, "lab/saved");
  const repo = resolve(webRoot, "..");

  async function save(req: IncomingMessage, res: ServerResponse) {
    let body: unknown;
    try {
      body = JSON.parse(await readBody(req));
    } catch {
      send(res, 400, { error: "Body is not JSON." });
      return;
    }
    const problem = validateSave(body);
    if (problem) {
      send(res, 422, { error: problem });
      return;
    }
    const { themeFile, config } = body as SaveRequest;
    const id = (JSON.parse(themeFile) as { id: string }).id;
    mkdirSync(savedDir, { recursive: true });
    const themePath = join(themesDir, `${id}.json`);
    const configPath = join(savedDir, `${id}-${config.seed}.json`);
    writeFileSync(themePath, themeFile.endsWith("\n") ? themeFile : `${themeFile}\n`);
    writeFileSync(configPath, `${JSON.stringify(config, null, 2)}\n`);
    send(res, 200, { theme: relative(repo, themePath), config: relative(repo, configPath) });
  }

  function list(res: ServerResponse) {
    let files: string[] = [];
    try {
      files = readdirSync(savedDir).filter((f) => f.endsWith(".json"));
    } catch {
      files = [];
    }
    const configs = files.toSorted().flatMap((file) => {
      try {
        return [
          { file, config: JSON.parse(readFileSync(join(savedDir, file), "utf8")) as unknown },
        ];
      } catch {
        return [];
      }
    });
    send(res, 200, { configs });
  }

  return {
    name: "atoll-lab-server",
    apply: "serve" as const,
    configureServer(server: { middlewares: Connect }) {
      server.middlewares.use((req, res, next) => {
        const path = (req.url ?? "").split("?")[0];
        if (path === "/api/lab/save" && req.method === "POST") {
          save(req, res).catch((error: unknown) => send(res, 500, { error: String(error) }));
        } else if (path === "/api/lab/list" && req.method === "GET") {
          list(res);
        } else {
          next();
        }
      });
    },
  };
}
