// A pretend Finder desktop: items, their rects (Atoll/Core/Layout.swift), and
// arrangements. Positions are icon centres in points, y down.

import { mulberry32, unionRect, type Rect } from "./terrain";

export type ItemKind = "folder" | "doc" | "image" | "pdf" | "archive";

export interface DesktopItem {
  id: string;
  name: string;
  kind: ItemKind;
  x: number;
  y: number;
}

export const ICON_SIZE = 64;
export const TEXT_SIZE = 12;
export const MENU_BAR = 24;
/** Finder's grid when it cleans up. */
const GRID_X = 104;
const GRID_Y = 100;

export type Measure = (text: string) => number;

export interface IconRects {
  image: Rect;
  label: Rect;
  bounds: Rect;
  lines: 1 | 2;
}

/** Icon image plus the label under it, like `iconRectInPoints`. */
export function iconRects(item: DesktopItem, measure: Measure): IconRects {
  const s = ICON_SIZE;
  const image = { x: item.x - s / 2, y: item.y - s / 2, w: s, h: s };
  const maxWidth = 2 * s + 16;
  const measured = measure(item.name) + 8;
  const w = Math.min(measured, maxWidth);
  const lines = measured > maxWidth ? 2 : 1;
  const h = lines * 1.25 * TEXT_SIZE;
  const label = { x: item.x - w / 2, y: image.y + s + 4, w, h };
  return { image, label, bounds: unionRect(image, label), lines };
}

/** Keeps the whole icon and label on screen and below the menu bar. */
export function clampItem(item: DesktopItem, w: number, h: number): DesktopItem {
  const half = ICON_SIZE / 2;
  return {
    ...item,
    x: Math.min(Math.max(item.x, half + 24), w - half - 24),
    y: Math.min(Math.max(item.y, MENU_BAR + half + 8), h - half - 40),
  };
}

let counter = 0;
export const newId = (prefix = "item") =>
  `${prefix}-${Date.now().toString(36)}-${(counter++).toString(36)}`;

/** A lived-in desktop: a column on the right, a pair mid-screen, one lone folder. */
export function initialItems(w: number, h: number): DesktopItem[] {
  const right = w - 70;
  const top = MENU_BAR + 56;
  const items: DesktopItem[] = [
    { id: "projects", name: "Projects", kind: "folder", x: right, y: top },
    { id: "invoices", name: "Invoices 2026", kind: "folder", x: right, y: top + GRID_Y },
    {
      id: "shot",
      name: "Screenshot 2026-11-30 at 09.41.12.png",
      kind: "image",
      x: right,
      y: top + GRID_Y * 2,
    },
    { id: "resume", name: "Résumé.pdf", kind: "pdf", x: right - GRID_X, y: top },
    { id: "notes", name: "notes.md", kind: "doc", x: w * 0.42, y: h * 0.44 },
    { id: "moodboard", name: "moodboard.png", kind: "image", x: w * 0.42 + 96, y: h * 0.44 + 28 },
    { id: "trip", name: "Trip photos", kind: "folder", x: w * 0.16, y: h * 0.7 },
  ];
  return items.map((it) => clampItem(it, w, h));
}

/** Finder's Clean Up: a grid from the top-right corner, down each column. */
export function cleanUp(items: DesktopItem[], w: number, h: number): DesktopItem[] {
  const rows = Math.max(1, Math.floor((h - MENU_BAR - 60) / GRID_Y));
  const ordered = items.toSorted((a, b) => a.name.localeCompare(b.name));
  const byId = new Map(
    ordered.map((it, i) => {
      const col = Math.floor(i / rows);
      const row = i % rows;
      return [
        it.id,
        clampItem({ ...it, x: w - 70 - col * GRID_X, y: MENU_BAR + 56 + row * GRID_Y }, w, h),
      ];
    }),
  );
  return items.map((it) => byId.get(it.id)!);
}

const MESS_NAMES = [
  "Screenshot 2026-12-01 at 10.02.44.png",
  "Untitled.txt",
  "final-final-v3.key",
  "IMG_4471.heic",
  "download (2).zip",
  "Q4 numbers.numbers",
  "Screen Recording 2026-11-28.mov",
  "receipt.pdf",
  "todo.txt",
  "logo-dark.svg",
  "Archive.zip",
  "IMG_4472.heic",
];

const kindOf = (name: string): ItemKind => {
  if (/\.(png|heic|svg|mov)$/.test(name)) return "image";
  if (name.endsWith(".pdf")) return "pdf";
  if (name.endsWith(".zip")) return "archive";
  return "doc";
};

/** Drops `count` files at random, the way a busy week does. */
export function makeMess(count: number, w: number, h: number, seed: number): DesktopItem[] {
  const rng = mulberry32(seed);
  return Array.from({ length: count }, () => {
    const name = MESS_NAMES[Math.floor(rng() * MESS_NAMES.length)]!;
    return clampItem(
      {
        id: newId("mess"),
        name,
        kind: kindOf(name),
        x: 60 + rng() * (w - 120),
        y: 60 + rng() * (h - 120),
      },
      w,
      h,
    );
  }).map((it, i) => ({
    ...it,
    name: i % 3 === 0 ? it.name : it.name.replace(/(\.\w+)$/, ` ${i}$1`),
  }));
}

/** An empty spot for a new item: the first free cell of the clean-up grid. */
export function freeSpot(items: DesktopItem[], w: number, h: number): { x: number; y: number } {
  const rows = Math.max(1, Math.floor((h - MENU_BAR - 60) / GRID_Y));
  for (let col = 0; col < 12; col++) {
    for (let row = 0; row < rows; row++) {
      const x = w - 70 - col * GRID_X;
      const y = MENU_BAR + 56 + row * GRID_Y;
      if (items.every((it) => Math.hypot(it.x - x, it.y - y) > 60)) return { x, y };
    }
  }
  return { x: w / 2, y: h / 2 };
}

export function folderName(items: DesktopItem[]): string {
  const taken = new Set(items.map((it) => it.name));
  if (!taken.has("untitled folder")) return "untitled folder";
  for (let i = 2; ; i++) if (!taken.has(`untitled folder ${i}`)) return `untitled folder ${i}`;
}
