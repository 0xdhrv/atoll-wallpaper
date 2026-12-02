// Writes public/atoll-loop.svg for the GitHub README: a pixel-art desktop on the
// Beach scene where a folder is dragged across the water, its island sinks and
// a new one grows under it, then it goes back home.
//
// The terrain comes from src/lib/atoll/terrain.ts, the same field the website
// and the app draw, shaded like the shore shader in pixel-art mode. GitHub
// serves README SVGs through <img>, so the frames are one inlined PNG sprite
// sheet stepped through with SMIL (no scripts, no external references).
//
// Usage: node scripts/readme-svg.mjs
import { writeFileSync } from "node:fs";
import { crc32, deflateSync } from "node:zlib";

import { DEFAULT_SETTINGS, fieldValue, terrainParams } from "../src/lib/atoll/terrain.ts";
import { themeById } from "../src/lib/atoll/themes.ts";

const W = 224; // pixels
const H = 124;
const CELL = 4; // points per pixel, the app's default pixel size
const SCALE = 3;
const TICK = 0.1; // seconds per frame
const LOOP = 12; // seconds; every periodic effect divides it

const theme = themeById("beach");
const params = terrainParams(theme, DEFAULT_SETTINGS, 5);
const bands = params.bands;

// --- Colour --------------------------------------------------------------

const hex = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));
const mix = (a, b, x) => a.map((v, i) => Math.round(v + (b[i] - v) * x));
const pal = Object.fromEntries(Object.entries(theme.palette).map(([k, v]) => [k, hex(v)]));

// --- Noise ---------------------------------------------------------------

function hash(x, y) {
  let h = Math.imul(x | 0, 374761393) ^ Math.imul(y | 0, 668265263) ^ params.seed;
  h = Math.imul(h ^ (h >>> 13), 1274126177);
  return ((h ^ (h >>> 16)) >>> 0) / 4294967296;
}

/** Smooth value noise in -1...1. */
function noise(x, y) {
  const x0 = Math.floor(x);
  const y0 = Math.floor(y);
  const fx = x - x0;
  const fy = y - y0;
  const sx = fx * fx * (3 - 2 * fx);
  const sy = fy * fy * (3 - 2 * fy);
  const a = hash(x0, y0);
  const b = hash(x0 + 1, y0);
  const c = hash(x0, y0 + 1);
  const d = hash(x0 + 1, y0 + 1);
  return (a + (b - a) * sx + (c - a) * sy + (a - b - c + d) * sx * sy) * 2 - 1;
}

const BAYER = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map((v) => (v + 0.5) / 16);
const bayer = (x, y) => BAYER[(y % 4) * 4 + (x % 4)];
const smoothstep = (a, b, x) => {
  const t = Math.min(Math.max((x - a) / (b - a), 0), 1);
  return t * t * (3 - 2 * t);
};
const qz = (k, levels, d) => Math.min(Math.max(Math.floor(k * levels + d) / levels, 0), 1);

// --- Sprites -------------------------------------------------------------

const SPRITE_COLORS = {
  K: [24, 28, 33], // outline and cursor
  W: [255, 255, 255],
  f: [138, 203, 247], // folder front
  F: [92, 172, 232], // folder back and tab
  e: [64, 140, 206], // folder edge
  p: [236, 240, 244], // paper
  g: [176, 186, 198], // paper lines and fold
  s: [126, 200, 240], // photo sky
  h: [92, 170, 92], // photo hill
  y: [255, 214, 92], // photo sun
};

const FOLDER = [
  "................",
  "................",
  "................",
  ".FFFFF..........",
  "FFFFFFF.........",
  "FFFFFFFFFFFFFFF.",
  "Fffffffffffffff.",
  "ffffffffffffffff",
  "ffffffffffffffff",
  "ffffffffffffffff",
  "ffffffffffffffff",
  "ffffffffffffffff",
  "ffffffffffffffff",
  "ffffffffffffffff",
  "eeeeeeeeeeeeeeee",
  "................",
];

const DOC = [
  "................",
  "...pppppppgp....",
  "...pppppppggp...",
  "...pppppppgggp..",
  "...ppppppppppp..",
  "...ppgggggggpp..",
  "...ppppppppppp..",
  "...ppgggggggpp..",
  "...ppppppppppp..",
  "...ppggggggppp..",
  "...ppppppppppp..",
  "...ppgggggggpp..",
  "...ppppppppppp..",
  "...ppppppppppp..",
  "...ggggggggggg..",
  "................",
];

const IMAGE = [
  "................",
  "................",
  "................",
  ".pppppppppppppp.",
  ".pssssssssssyyp.",
  ".pssssssssssyyp.",
  ".pssssssssssssp.",
  ".psssssshhsssp..",
  ".psssshhhhhsssp.",
  ".psshhhhhhhhhsp.",
  ".phhhhhhhhhhhhp.",
  ".phhhhhhhhhhhhp.",
  ".pppppppppppppp.",
  ".gggggggggggggg.",
  "................",
  "................",
].map((row) => row.padEnd(16, "."));

const CURSOR = [
  "K.......",
  "KK......",
  "KWK.....",
  "KWWK....",
  "KWWWK...",
  "KWWWWK..",
  "KWWWWWK.",
  "KWWWWWWK",
  "KWWWKKKK",
  "KWKWK...",
  "KK.KWK..",
  "K...KWK.",
  "....KK..",
];

const SPRITES = { folder: FOLDER, doc: DOC, image: IMAGE };

// 3 × 5 capitals for the labels. Finder's labels are smaller than this at 4 pt
// per pixel, but these stay readable at three times the size.
const FONT = {
  A: ["###", "#.#", "###", "#.#", "#.#"],
  C: ["###", "#..", "#..", "#..", "###"],
  D: ["##.", "#.#", "#.#", "#.#", "##."],
  E: ["###", "#..", "##.", "#..", "###"],
  G: ["###", "#..", "#.#", "#.#", "###"],
  H: ["#.#", "#.#", "###", "#.#", "#.#"],
  I: ["###", ".#.", ".#.", ".#.", "###"],
  K: ["#.#", "#.#", "##.", "#.#", "#.#"],
  M: ["#.#", "###", "###", "#.#", "#.#"],
  N: ["##.", "#.#", "#.#", "#.#", "#.#"],
  O: ["###", "#.#", "#.#", "#.#", "###"],
  P: ["###", "#.#", "###", "#..", "#.."],
  R: ["##.", "#.#", "##.", "#.#", "#.#"],
  S: ["###", "#..", "###", "..#", "###"],
  T: ["###", ".#.", ".#.", ".#.", ".#."],
  U: ["#.#", "#.#", "#.#", "#.#", "###"],
  W: ["#.#", "#.#", "###", "###", "#.#"],
  X: ["#.#", "#.#", ".#.", "#.#", "#.#"],
  ".": ["...", "...", "...", "...", ".#."],
};
const textWidth = (text) => text.length * 4 - 1;

// --- The desktop ---------------------------------------------------------

const ITEMS = [
  { id: "work", name: "WORK", kind: "folder", x: 196, y: 24 },
  { id: "music", name: "MUSIC", kind: "folder", x: 196, y: 54 },
  { id: "todo", name: "TODO.TXT", kind: "doc", x: 128, y: 40 },
  { id: "cat", name: "CAT.PNG", kind: "image", x: 152, y: 58 },
  { id: "photos", name: "PHOTOS", kind: "folder", x: 32, y: 84 },
];
const HOME = { x: 32, y: 84 };
const AWAY = { x: 100, y: 82 };

/** Image plus label under it, in pixels, like `iconRects`. */
function itemRect(item, at = item) {
  const label = textWidth(item.name) + 4;
  const w = Math.max(16, label);
  return { x: at.x - w / 2, y: at.y - 8, w, h: 16 + 1 + 7 };
}

// --- Timeline ------------------------------------------------------------

const ease = {
  inOut: (x) => (x < 0.5 ? 4 * x * x * x : 1 - (-2 * x + 2) ** 3 / 2),
  in: (x) => x * x * x,
  outBack: (x) => 1 + 2.2 * (x - 1) ** 3 + 1.2 * (x - 1) ** 2,
};
const clamp01 = (x) => Math.min(Math.max(x, 0), 1);
const lerp = (a, b, x) => a + (b - a) * x;
const lerpPt = (a, b, x) => ({ x: lerp(a.x, b.x, x), y: lerp(a.y, b.y, x) });

const REST = { x: 176, y: 106 }; // where the cursor idles
const GRAB = { x: 2, y: 2 }; // cursor tip offset from the icon centre
const plus = (p, o) => ({ x: p.x + o.x, y: p.y + o.y });

// Cursor keyframes: [time, position, dragging]
const CURSOR_KEYS = [
  [0, REST, false],
  [1.2, REST, false],
  [2.4, plus(HOME, GRAB), false],
  [2.7, plus(HOME, GRAB), true],
  [4.5, plus(AWAY, GRAB), true],
  [4.7, plus(AWAY, GRAB), false],
  [5.8, { x: 150, y: 100 }, false],
  [6.8, { x: 150, y: 100 }, false],
  [7.8, plus(AWAY, GRAB), false],
  [8.1, plus(AWAY, GRAB), true],
  [9.9, plus(HOME, GRAB), true],
  [10.1, plus(HOME, GRAB), false],
  [LOOP, REST, false],
];
const DROPS = [
  { at: 4.7, from: HOME, to: AWAY },
  { at: 10.1, from: AWAY, to: HOME },
];
const REACT = 0.15; // Atoll's Finder read after mouse-up
const GROW = 0.6; // TerrainAnimator.duration

function cursorAt(t) {
  for (let i = 1; i < CURSOR_KEYS.length; i++) {
    const [t0, p0, d0] = CURSOR_KEYS[i - 1];
    const [t1, p1] = CURSOR_KEYS[i];
    if (t <= t1) return { ...lerpPt(p0, p1, ease.inOut(clamp01((t - t0) / (t1 - t0)))), drag: d0 };
  }
  return { ...REST, drag: false };
}

/** Where the dragged folder's icon sits and which islands exist at `t`. */
function sceneAt(t) {
  const cursor = cursorAt(t);
  const photos = ITEMS.find((it) => it.id === "photos");
  // Finder's position for the folder: changes on drop.
  let finder = HOME;
  for (const d of DROPS) if (t >= d.at) finder = d.to;
  const icon = cursor.drag ? { x: cursor.x - GRAB.x, y: cursor.y - GRAB.y } : finder;

  const shapes = ITEMS.filter((it) => it !== photos).map((it) => shape(itemRect(it), 1));
  // The folder's islands: the old one sinks, the new one pops up.
  let land = [{ at: finder, t: 1 }];
  for (const d of DROPS) {
    const x = (t - d.at - REACT) / GROW;
    if (x >= 0 && x < 1) {
      land = [
        { at: d.from, t: 1 - ease.in(x) },
        { at: d.to, t: ease.outBack(x) },
      ];
    } else if (t >= d.at && x < 0) {
      land = [{ at: d.from, t: 1 }];
    }
  }
  for (const l of land) if (l.t > 0.001) shapes.push(shape(itemRect(photos, l.at), l.t));
  return { cursor, icon, shapes };
}

/** A pixel rect as a field shape in points. */
const shape = (r, t) => ({
  cx: (r.x + r.w / 2) * CELL,
  cy: (r.y + r.h / 2) * CELL,
  hw: (r.w / 2) * CELL,
  hh: (r.h / 2) * CELL,
  t,
});

// Ripples: one every 0.4 s while the cursor moves over water.
const RIPPLE_LIFE = 0.9;
function ripplesAt(t) {
  const out = [];
  for (let k = 0; k * 0.4 < LOOP; k++) {
    const born = k * 0.4;
    for (const time of [born, born - LOOP]) {
      const age = t - time;
      if (age < 0 || age > RIPPLE_LIFE) continue;
      const a = cursorAt(born);
      const b = cursorAt(born + 0.1);
      if (Math.hypot(a.x - b.x, a.y - b.y) < 0.6) continue;
      out.push({ x: a.x, y: a.y, r: 1 + (age / RIPPLE_LIFE) * 7, fade: age / RIPPLE_LIFE });
    }
  }
  return out;
}

// --- Rendering -----------------------------------------------------------

const TAU = Math.PI * 2;

function renderFrame(t) {
  const { cursor, icon, shapes } = sceneAt(t);
  const ripples = ripplesAt(t);
  const near = bands.near + params.shallowsExtra;
  const px = Array.from({ length: W * H });

  for (let y = 0; y < H; y++) {
    for (let x = 0; x < W; x++) {
      const pt = { x: (x + 0.5) * CELL, y: (y + 0.5) * CELL };
      const s =
        fieldValue(pt, shapes, params) +
        params.windingAmplitude * noise(pt.x / 70, pt.y / 70) +
        2 * noise(pt.x / 23 + 50, pt.y / 23);
      const d = bayer(x, y);
      let c;
      if (s <= bands.plate) c = pal.plate;
      else if (s <= 0) c = mix(pal.plate, pal.edge, qz(smoothstep(bands.plate, 0, s), 2, d));
      else {
        const k = smoothstep(bands.line, near, s);
        c = mix(pal.near, pal.far, qz(k, 4, d));
        // Waves rolling in, two crests per 2.4 s.
        if (s < near + 20 && s > bands.line + 3) {
          const phase = (s - (t / LOOP) * 5 * 16 + 4 * noise(pt.x / 90, pt.y / 90)) / 16;
          const crest = phase - Math.floor(phase);
          if (crest < 0.12 && smoothstep(near * 0.5, near + 20, s) < 0.5)
            c = mix(c, pal.line, 0.35);
        }
        // Sun glints in deep water.
        if (s > near + 8) {
          const cx = Math.floor(x / 4);
          const cy = Math.floor(y / 4);
          const h = hash(cx + 77, cy + 13);
          const cycles = 2 + Math.floor(h * 5);
          const on = ((t / LOOP) * cycles + h * 7) % 1 > 0.55;
          const sx = Math.floor(h * 3.9);
          const sy = Math.floor(((h * 13) % 1) * 3.9);
          if (h > 0.93 && on && x % 4 === sx && y % 4 === sy) c = pal.accent;
        }
        // Ripples under the cursor.
        for (const r of ripples) {
          const dist = Math.hypot(x + 0.5 - r.x, y + 0.5 - r.y);
          if (Math.abs(dist - r.r) < 0.5 && s > bands.line && d > r.fade * r.fade)
            c = mix(c, pal.line, 0.55);
        }
        const breathe =
          0.7 + 0.3 * Math.sin((t / LOOP) * TAU * 2 + noise(pt.x / 80, pt.y / 80) * 2.5);
        if (s <= bands.line * breathe) c = pal.line;
      }
      px[y * W + x] = c;
    }
  }

  const put = (x, y, c) => {
    if (x >= 0 && y >= 0 && x < W && y < H) px[y * W + x] = c;
  };
  const drawSprite = (rows, ox, oy) => {
    rows.forEach((row, j) =>
      [...row].forEach((ch, i) => {
        if (ch !== ".") put(ox + i, oy + j, SPRITE_COLORS[ch]);
      }),
    );
  };
  const drawLabel = (text, cx, top) => {
    let x = Math.round(cx - textWidth(text) / 2);
    for (const ch of text) {
      FONT[ch].forEach((row, j) =>
        [...row].forEach((on, i) => {
          if (on === "#") put(x + i, top + j, SPRITE_COLORS.W);
        }),
      );
      x += 4;
    }
  };

  for (const it of ITEMS) {
    const at = it.id === "photos" ? icon : it;
    const x = Math.round(at.x);
    const y = Math.round(at.y);
    drawSprite(SPRITES[it.kind], x - 8, y - 8);
    drawLabel(it.name, x, y + 9);
  }
  drawSprite(CURSOR, Math.round(cursor.x), Math.round(cursor.y));
  return px;
}

// --- Encoding ------------------------------------------------------------

const frames = [];
for (let i = 0; i < Math.round(LOOP / TICK); i++) frames.push(renderFrame(i * TICK));

const palette = [];
const index = new Map();
const pixels = new Uint8Array(W * H * frames.length);
frames.forEach((frame, f) =>
  frame.forEach((c, i) => {
    const key = c.join(",");
    if (!index.has(key)) {
      index.set(key, palette.length);
      palette.push(c);
    }
    pixels[f * W * H + i] = index.get(key);
  }),
);
if (palette.length > 256) throw new Error(`${palette.length} colours, PNG palette holds 256`);

function chunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type, "ascii"), data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(body) >>> 0);
  return Buffer.concat([len, body, crc]);
}

function png(width, height, rows) {
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 3; // indexed colour
  const raw = Buffer.alloc((width + 1) * height);
  for (let y = 0; y < height; y++) {
    raw[y * (width + 1)] = 0;
    raw.set(rows.subarray(y * width, (y + 1) * width), y * (width + 1) + 1);
  }
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk("IHDR", ihdr),
    chunk("PLTE", Buffer.from(palette.flat())),
    chunk("IDAT", deflateSync(raw, { level: 9, memLevel: 9 })),
    chunk("IEND", Buffer.alloc(0)),
  ]);
}

const sheet = png(W, H * frames.length, pixels).toString("base64");
const keyTimes = frames.map((_, i) => (i / frames.length).toFixed(4)).join(";");
const values = frames.map((_, i) => -i * H).join(";");
const label =
  "Atoll on a pixel-art desktop: a folder is dragged across the water, its island sinks and a new one grows under it";

const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${W * SCALE}" height="${H * SCALE}" viewBox="0 0 ${W} ${H}" role="img" aria-label="${label}">
<clipPath id="r"><rect width="${W}" height="${H}" rx="4"/></clipPath>
<g clip-path="url(#r)">
<image href="data:image/png;base64,${sheet}" width="${W}" height="${H * frames.length}" style="image-rendering:pixelated" image-rendering="optimizeSpeed">
<animate attributeName="y" dur="${LOOP}s" repeatCount="indefinite" calcMode="discrete" keyTimes="${keyTimes}" values="${values}"/>
</image>
</g>
</svg>
`;

const out = new URL("../public/atoll-loop.svg", import.meta.url);
writeFileSync(out, svg);
console.log(
  `public/atoll-loop.svg: ${frames.length} frames, ${LOOP}s, ${palette.length} colours, ${(svg.length / 1024).toFixed(1)} KB`,
);
