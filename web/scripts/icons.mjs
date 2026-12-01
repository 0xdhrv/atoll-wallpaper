// Writes the favicon set into public/ from one 16 × 16 pixel map: favicon.svg,
// favicon.ico (16, 32, 48), apple-touch-icon.png, icon-192/512.png and the web
// manifest. Pixel art scales by whole pixels, so every size stays crisp.
//
// Usage: node scripts/icons.mjs
import { writeFileSync } from "node:fs";
import { crc32, deflateSync } from "node:zlib";

// Beach theme colours (Atoll/Themes/beach.json), with lighter sand so the ring
// reads at 16 px.
const COLORS = {
  "~": "#1FA2B5", // deep water
  "-": "#7ED8D2", // shallows and the lagoon
  s: "#E2C996", // sand
  d: "#C29D68", // sand in shadow
  g: "#2E7D4F", // palm
};

const SIZE = 16;
const C = (SIZE - 1) / 2;

function cell(x, y) {
  if ((x === 5 && y === 4) || (x === 6 && y === 4) || (x === 5 && y === 5)) return "g";
  const d = Math.hypot(x - C, y - C);
  if (d < 2.3) return "-";
  if (d < 4.7) return x - C + (y - C) > 1.5 ? "d" : "s";
  if (d < 6) return "-";
  return "~";
}

const grid = Array.from({ length: SIZE }, (_, y) =>
  Array.from({ length: SIZE }, (_, x) => cell(x, y)),
);

const hex = (h) => [1, 3, 5].map((i) => Number.parseInt(h.slice(i, i + 2), 16));

/** Rounded-square mask in grid units: corners of radius 3 go transparent. */
function inside(px, py, scale, radius) {
  const r = radius * scale;
  const size = SIZE * scale;
  const cx = Math.min(Math.max(px + 0.5, r), size - r);
  const cy = Math.min(Math.max(py + 0.5, r), size - r);
  return Math.hypot(px + 0.5 - cx, py + 0.5 - cy) <= r;
}

/** RGBA PNG of the grid at `scale`, inside a `size` canvas filled with deep water. */
function png(scale, { size = SIZE * scale, radius = 0 } = {}) {
  const pad = Math.floor((size - SIZE * scale) / 2);
  const bg = [...hex(COLORS["~"]), 255];
  const rows = [];
  for (let y = 0; y < size; y++) {
    const row = [0];
    for (let x = 0; x < size; x++) {
      const gx = Math.floor((x - pad) / scale);
      const gy = Math.floor((y - pad) / scale);
      const onGrid = gx >= 0 && gy >= 0 && gx < SIZE && gy < SIZE;
      let rgba = onGrid ? [...hex(COLORS[grid[gy][gx]]), 255] : bg;
      if (radius && !inside(x, y, size / SIZE, radius)) rgba = [0, 0, 0, 0];
      row.push(...rgba);
    }
    rows.push(Buffer.from(row));
  }
  const chunk = (type, data) => {
    const len = Buffer.alloc(4);
    len.writeUInt32BE(data.length);
    const body = Buffer.concat([Buffer.from(type), data]);
    const crc = Buffer.alloc(4);
    crc.writeUInt32BE(crc32(body));
    return Buffer.concat([len, body, crc]);
  };
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(size, 0);
  ihdr.writeUInt32BE(size, 4);
  ihdr.writeUInt8(8, 8); // bit depth
  ihdr.writeUInt8(6, 9); // RGBA
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk("IHDR", ihdr),
    chunk("IDAT", deflateSync(Buffer.concat(rows))),
    chunk("IEND", Buffer.alloc(0)),
  ]);
}

/** ICO holding PNG images, which every current browser reads. */
function ico(images) {
  const header = Buffer.alloc(6);
  header.writeUInt16LE(1, 2);
  header.writeUInt16LE(images.length, 4);
  let offset = 6 + 16 * images.length;
  const entries = images.map(({ size, data }) => {
    const e = Buffer.alloc(16);
    e.writeUInt8(size % 256, 0);
    e.writeUInt8(size % 256, 1);
    e.writeUInt16LE(1, 4);
    e.writeUInt16LE(32, 6);
    e.writeUInt32LE(data.length, 8);
    e.writeUInt32LE(offset, 12);
    offset += data.length;
    return e;
  });
  return Buffer.concat([header, ...entries, ...images.map((i) => i.data)]);
}

function svg() {
  const rects = [];
  for (let y = 0; y < SIZE; y++) {
    let x = 0;
    while (x < SIZE) {
      const c = grid[y][x];
      let end = x + 1;
      while (end < SIZE && grid[y][end] === c) end++;
      if (c !== "~")
        rects.push(`<rect x="${x}" y="${y}" width="${end - x}" height="1" fill="${COLORS[c]}"/>`);
      x = end;
    }
  }
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${SIZE} ${SIZE}" shape-rendering="crispEdges">
<clipPath id="r"><rect width="${SIZE}" height="${SIZE}" rx="3"/></clipPath>
<g clip-path="url(#r)"><rect width="${SIZE}" height="${SIZE}" fill="${COLORS["~"]}"/>${rects.join("")}</g>
</svg>
`;
}

const out = (name, data) => {
  writeFileSync(new URL(`../public/${name}`, import.meta.url), data);
  console.log(`✓ public/${name}`);
};

out("favicon.svg", svg());
out(
  "favicon.ico",
  ico([1, 2, 3].map((scale) => ({ size: SIZE * scale, data: png(scale, { radius: 3 }) }))),
);
// iOS rounds the corners itself and wants no transparency.
out("apple-touch-icon.png", png(11, { size: 180 }));
out("icon-192.png", png(12));
out("icon-512.png", png(32));
out(
  "site.webmanifest",
  `${JSON.stringify(
    {
      name: "Atoll",
      short_name: "Atoll",
      description: "A live wallpaper for macOS that grows a landscape around your desktop icons.",
      start_url: "/",
      display: "browser",
      background_color: "#0a0a0a",
      theme_color: "#0a0a0a",
      icons: [
        { src: "/icon-192.png", sizes: "192x192", type: "image/png" },
        { src: "/icon-512.png", sizes: "512x512", type: "image/png" },
        { src: "/icon-512.png", sizes: "512x512", type: "image/png", purpose: "maskable" },
      ],
    },
    null,
    2,
  )}\n`,
);
