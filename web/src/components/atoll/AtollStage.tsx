import { useEffect, useRef, useState } from "react";

import { golden, lighting, nightness, paletteForLighting, rgbToHex } from "@/lib/atoll/color";
import {
  clampItem,
  iconRects,
  initialItems,
  ICON_SIZE,
  MENU_BAR,
  TEXT_SIZE,
  type DesktopItem,
} from "@/lib/atoll/desktop";
import { AtollEngine, type DesktopRect, type IslandLabel } from "@/lib/atoll/engine";
import type { Point, Rect } from "@/lib/atoll/terrain";
import { themeById } from "@/lib/atoll/themes";
import { cn } from "@/lib/utils";

import { DesktopIcon } from "./DesktopIcon";
import { formatClock } from "./format";
import { play } from "./sounds";
import {
  getState,
  setState,
  subscribe,
  startClientState,
  tickClock,
  useAtoll,
  type AtollState,
} from "./store";

/** CSS pixels per point: the pretend screen is about `screenWidth` pt wide. */
const ptScaleFor = (cssW: number, screenWidth = 1100) =>
  Math.min(Math.max(cssW / screenWidth, 0.5), 1);
const MAX_PIXELS = 2_600_000;
const LABEL_FONT = `${TEXT_SIZE}px -apple-system, BlinkMacSystemFont, "Inter", system-ui, sans-serif`;
const ISLAND_FONT = `italic 13px -apple-system, BlinkMacSystemFont, "Inter", system-ui, sans-serif`;

let measureCtx: CanvasRenderingContext2D | null = null;
const measured = new Map<string, number>();
/** Text width in points. Cached: every icon re-measures on each drag frame. */
function measure(text: string, font = LABEL_FONT): number {
  const key = `${font}|${text}`;
  const hit = measured.get(key);
  if (hit !== undefined) return hit;
  measureCtx ??= document.createElement("canvas").getContext("2d");
  if (!measureCtx) return text.length * 6.5;
  measureCtx.font = font;
  const w = measureCtx.measureText(text).width;
  measured.set(key, w);
  return w;
}

function desktopRects(items: DesktopItem[]): DesktopRect[] {
  return items.map((it) => ({
    id: it.id,
    rect: iconRects(it, measure).bounds,
    name: it.name,
    folder: it.kind === "folder",
    kind: it.kind,
    modified: it.modified,
  }));
}

function lightFor(s: AtollState) {
  const theme = themeById(s.themeId);
  const light = lighting(s.light.minutes, s.day);
  return { theme, light, palette: paletteForLighting(theme, light) };
}

interface Drag {
  id: string;
  pointerId: number;
  start: Point;
  offset: Point;
  moved: boolean;
  at: Point;
}

interface Props {
  /** Pins state before the clock and preferences apply, e.g. for the social card. */
  initial?: Partial<AtollState>;
  /** How many points wide the pretend screen is; fewer points draw bigger icons. */
  screenWidth?: number;
}

export default function AtollStage({ initial, screenWidth }: Props) {
  // Read once, on mount: the engine and its listeners are set up a single time.
  const setup = useRef({ initial, screenWidth });
  const frameRef = useRef<HTMLElement>(null);
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const engineRef = useRef<AtollEngine | null>(null);
  const [ptScale, setPtScale] = useState(0.75);
  const [labels, setLabels] = useState<IslandLabel[]>([]);
  const [labelsShown, setLabelsShown] = useState(true);
  const [drag, setDrag] = useState<Drag | null>(null);
  const items = useAtoll((s) => s.items);
  const selected = useAtoll((s) => s.selected);
  const outlines = useAtoll((s) => s.outlines);
  const minutes = useAtoll((s) => s.light.minutes);
  const themeId = useAtoll((s) => s.themeId);
  const helm = useAtoll((s) => s.helm);
  const webglFailed = useAtoll((s) => s.webglFailed);
  const [ink, setInk] = useState("#0F6170");

  // Engine lifetime, sizing and store wiring.
  useEffect(() => {
    const canvas = canvasRef.current;
    const frame = frameRef.current;
    if (!canvas || !frame) return;
    const { initial: initialState, screenWidth: points } = setup.current;
    if (initialState) setState(initialState);
    let engine: AtollEngine;
    try {
      engine = new AtollEngine(canvas);
    } catch {
      // No landscape, but the desktop still lays out and its icons still move.
      const scale = ptScaleFor(frame.clientWidth, points);
      setPtScale(scale);
      const w = frame.clientWidth / scale;
      const h = frame.clientHeight / scale;
      setState({ webglFailed: true, ready: true, screen: { w, h }, items: initialItems(w, h) });
      startClientState();
      return;
    }
    engineRef.current = engine;
    engine.reducedMotion = matchMedia("(prefers-reduced-motion: reduce)").matches;

    const refreshLabels = () => {
      const s = getState();
      if (!s.namedIslands) {
        setLabels([]);
        return;
      }
      const h = 13 * 1.3;
      setLabels(engine.islandLabels((text) => ({ w: measure(text, ISLAND_FONT) + 2, h })));
    };
    // An opaque WebGL canvas is black until it draws; the frame's water colour shows until then.
    engine.onFirstFrame = () => {
      canvas.dataset.drawn = "";
    };
    engine.onSettle = () => {
      refreshLabels();
      setLabelsShown(true);
    };

    const last: { current: AtollState | null } = { current: null };
    // Resizing re-clamps icons; that jumps, it doesn't animate.
    const resizing = { current: false };
    const sync = () => {
      const s = getState();
      const prev = last.current;
      const first = prev === null;
      const { theme, light, palette } = lightFor(s);
      if (first || s.themeId !== prev!.themeId) {
        engine.setTheme(theme, s.settings, palette);
      } else if (s.settings !== prev!.settings) {
        engine.setSettings(s.settings);
      }
      if (
        first ||
        s.themeId !== prev!.themeId ||
        s.light.minutes !== prev!.light.minutes ||
        s.day !== prev!.day
      ) {
        engine.setLight(palette, nightness(light), golden(light));
        setInk(rgbToHex(palette.shadow));
      }
      let relabel = first || s.namedIslands !== prev!.namedIslands || s.settings !== prev!.settings;
      if (first || s.items !== prev!.items) {
        const animate = !first && !resizing.current && prev!.items.length > 0;
        engine.setRects(desktopRects(s.items), animate);
        if (animate && !engine.reducedMotion) setLabelsShown(false);
        relabel = true;
      }
      if (s.themeId !== prev?.themeId) relabel = true;
      if (relabel) refreshLabels();
      if (!s.helm) {
        engine.steering = null;
        engine.steerTarget = null;
      } else {
        engine.steering ??= { x: 0, y: 0 };
      }
      last.current = s;
    };

    const resize = () => {
      const r = { width: frame.clientWidth, height: frame.clientHeight };
      if (r.width < 2 || r.height < 2) return;
      const scale = ptScaleFor(r.width, points);
      let dpr = Math.min(devicePixelRatio || 1, 2);
      if (r.width * r.height * dpr * dpr > MAX_PIXELS)
        dpr = Math.sqrt(MAX_PIXELS / (r.width * r.height));
      engine.resize(r.width, r.height, scale, dpr);
      setPtScale(scale);
      const w = engine.width;
      const h = engine.height;
      const s = getState();
      const placed =
        s.items.length === 0 ? initialItems(w, h) : s.items.map((it) => clampItem(it, w, h));
      resizing.current = true;
      setState({ screen: { w, h }, items: placed, ready: true });
      sync();
      resizing.current = false;
    };

    sync();
    resize();
    const unsubscribe = subscribe(sync);
    startClientState();
    const ro = new ResizeObserver(resize);
    ro.observe(frame);
    const io = new IntersectionObserver(([entry]) =>
      engine.setActive(Boolean(entry?.isIntersecting)),
    );
    io.observe(frame);
    const clock = setInterval(tickClock, 30_000);
    return () => {
      unsubscribe();
      ro.disconnect();
      io.disconnect();
      clearInterval(clock);
      engine.destroy();
      engineRef.current = null;
    };
  }, []);

  // Play mode: arrow keys steer the first visitor; Escape lets go.
  useEffect(() => {
    if (!helm) return;
    const keys = new Set<string>();
    const update = () => {
      const engine = engineRef.current;
      if (!engine) return;
      const x = Number(keys.has("ArrowRight")) - Number(keys.has("ArrowLeft"));
      const y = Number(keys.has("ArrowDown")) - Number(keys.has("ArrowUp"));
      engine.steering = { x, y };
    };
    const down = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        setState({ helm: false });
        return;
      }
      if (!e.key.startsWith("Arrow")) return;
      if (e.target instanceof Element && e.target.closest("input, select, textarea, [data-icon]")) {
        return;
      }
      e.preventDefault();
      keys.add(e.key);
      update();
    };
    const up = (e: KeyboardEvent) => {
      keys.delete(e.key);
      update();
    };
    addEventListener("keydown", down);
    addEventListener("keyup", up);
    return () => {
      removeEventListener("keydown", down);
      removeEventListener("keyup", up);
      if (engineRef.current) engineRef.current.steering = null;
    };
  }, [helm]);

  const toPoints = (e: { clientX: number; clientY: number }): Point => {
    const r = frameRef.current!.getBoundingClientRect();
    return { x: (e.clientX - r.left) / ptScale, y: (e.clientY - r.top) / ptScale };
  };

  // Cursor: a trailing ring over open space, fireflies wake, visitors shy away.
  const lastTrail = useRef<{ p: Point; t: number } | null>(null);
  const onPointerMove = (e: React.PointerEvent) => {
    const engine = engineRef.current;
    if (!engine) return;
    const p = toPoints(e);
    if (helmPointer.current === e.pointerId) engine.steerTarget = p;
    if (e.pointerType === "touch") return;
    engine.cursor = p;
    const now = e.timeStamp;
    const last = lastTrail.current;
    const far = !last || Math.hypot(last.p.x - p.x, last.p.y - p.y) > 28;
    const rested = !last || now - last.t > 90;
    if (far && rested && !drag && engine.isOpen(p)) {
      engine.addRipple(p, false);
      lastTrail.current = { p, t: now };
    }
  };

  // At the helm, pressing on the desktop heads the visitor for that spot:
  // the pointer and touch twin of the arrow keys.
  const helmPointer = useRef<number | null>(null);
  const onBackgroundDown = (e: React.PointerEvent) => {
    if (e.target !== e.currentTarget) return;
    setState({ selected: null });
    const engine = engineRef.current;
    const p = toPoints(e);
    if (helm && engine) {
      e.currentTarget.setPointerCapture(e.pointerId);
      helmPointer.current = e.pointerId;
      engine.steerTarget = p;
      return;
    }
    if (engine?.isOpen(p)) {
      engine.addRipple(p, true);
      play("splash");
    }
  };
  const onBackgroundUp = (e: React.PointerEvent) => {
    if (helmPointer.current !== e.pointerId) return;
    helmPointer.current = null;
    if (engineRef.current) engineRef.current.steerTarget = null;
  };

  const commitMove = (id: string, x: number, y: number) => {
    setState((s) => ({
      items: s.items.map((it) =>
        it.id === id ? clampItem({ ...it, x, y }, s.screen.w, s.screen.h) : it,
      ),
    }));
  };

  const onIconDown = (e: React.PointerEvent, item: DesktopItem) => {
    if (e.button !== 0) return;
    e.stopPropagation();
    e.currentTarget.setPointerCapture(e.pointerId);
    const p = toPoints(e);
    setState({ selected: item.id });
    play("tap", 0.5);
    setDrag({
      id: item.id,
      pointerId: e.pointerId,
      start: p,
      offset: { x: item.x - p.x, y: item.y - p.y },
      moved: false,
      at: { x: item.x, y: item.y },
    });
  };

  const onIconMove = (e: React.PointerEvent) => {
    if (!drag || e.pointerId !== drag.pointerId) return;
    const p = toPoints(e);
    const moved = drag.moved || Math.hypot(p.x - drag.start.x, p.y - drag.start.y) > 4;
    setDrag({ ...drag, moved, at: { x: p.x + drag.offset.x, y: p.y + drag.offset.y } });
  };

  const onIconUp = (e: React.PointerEvent) => {
    if (!drag || e.pointerId !== drag.pointerId) return;
    if (drag.moved) {
      commitMove(drag.id, drag.at.x, drag.at.y);
      play("land");
    }
    setDrag(null);
  };

  const onIconKey = (e: React.KeyboardEvent<HTMLButtonElement>, item: DesktopItem) => {
    const step = e.shiftKey ? 96 : 24;
    const delta: Record<string, Point> = {
      ArrowLeft: { x: -step, y: 0 },
      ArrowRight: { x: step, y: 0 },
      ArrowUp: { x: 0, y: -step },
      ArrowDown: { x: 0, y: step },
    };
    if (e.key === "Escape") {
      e.currentTarget.blur();
      setState({ selected: null });
      return;
    }
    const d = delta[e.key];
    if (!d) return;
    e.preventDefault();
    commitMove(item.id, item.x + d.x, item.y + d.y);
    play("tap", 0.4);
  };

  const px = (v: number) => `${v * ptScale}px`;
  const box = (r: Rect) => ({ left: px(r.x), top: px(r.y), width: px(r.w), height: px(r.h) });

  return (
    <section
      ref={frameRef}
      className={cn(
        "relative size-full overflow-hidden rounded-[inherit] bg-[#1FA2B5] select-none [-webkit-touch-callout:none]",
        // Vertical swipes still scroll the page and pinch still zooms; at the helm
        // the stage owns every gesture so a held finger steers.
        helm ? "cursor-crosshair touch-none" : "touch-pan-y touch-pinch-zoom",
      )}
      onPointerMove={onPointerMove}
      onPointerLeave={() => engineRef.current && (engineRef.current.cursor = null)}
      onPointerDown={onBackgroundDown}
      onPointerUp={onBackgroundUp}
      onPointerCancel={onBackgroundUp}
      aria-roledescription="desktop"
      aria-label={`Atoll demo desktop, ${themeById(themeId).name} theme`}
      aria-describedby="atoll-stage-help"
    >
      <p id="atoll-stage-help" className="sr-only">
        Drag an icon to move its island, or focus an icon and use the arrow keys; hold Shift for
        bigger steps. Escape clears the selection.
      </p>
      <canvas
        ref={canvasRef}
        className="pointer-events-none absolute inset-0 size-full opacity-0 transition-opacity duration-300 ease-out data-drawn:opacity-100 motion-reduce:transition-none"
      />

      {webglFailed && (
        <p className="absolute inset-0 grid place-items-center p-6 text-center text-sm text-white">
          This browser can't run WebGL2, so the landscape can't draw here. The icons still move.
        </p>
      )}

      {/* Menu bar */}
      <div
        className="pointer-events-none absolute inset-x-0 top-0 flex items-center justify-between bg-white/20 px-[max(1.2em,calc(var(--stage-radius,0px)*0.55))] text-white backdrop-blur-md"
        style={{ height: px(MENU_BAR), fontSize: px(13) }}
      >
        <span className="font-semibold">Finder</span>
        <span className="flex items-center gap-[0.8em] tabular-nums">
          <AtollGlyph />
          {formatClock(minutes)}
        </span>
      </div>

      {/* Island names */}
      {labels.map((l) => (
        <span
          key={`${l.text}-${Math.round(l.x)}-${Math.round(l.y)}`}
          className={cn(
            "pointer-events-none absolute whitespace-nowrap italic transition-opacity duration-300",
            labelsShown ? "opacity-80" : "opacity-0",
          )}
          style={{
            left: px(l.x),
            top: px(l.y),
            fontSize: px(13),
            letterSpacing: px(0.6),
            color: ink,
          }}
        >
          {l.text}
        </span>
      ))}

      {/* Icons */}
      {items.map((item) => {
        const dragging = drag?.id === item.id && drag.moved;
        const pos = dragging ? { ...item, ...drag.at } : item;
        const r = iconRects(pos, measure);
        const isSelected = selected === item.id;
        return (
          <button
            key={item.id}
            type="button"
            data-icon
            className={cn(
              "absolute flex touch-none flex-col items-center outline-none focus-visible:[&>span:first-child]:ring-2 focus-visible:[&>span:first-child]:ring-white",
              dragging ? "z-20 cursor-grabbing opacity-75" : "cursor-default",
            )}
            style={{ left: px(pos.x - ICON_SIZE), top: px(r.image.y), width: px(ICON_SIZE * 2) }}
            onPointerDown={(e) => onIconDown(e, item)}
            onPointerMove={onIconMove}
            onPointerUp={onIconUp}
            onPointerCancel={() => setDrag(null)}
            onKeyDown={(e) => onIconKey(e, item)}
            onFocus={() => setState({ selected: item.id })}
            aria-label={`${item.name}, ${item.kind}`}
          >
            <span
              className={cn("block rounded-[12%] p-[3%]", isSelected && "bg-black/25")}
              style={{ width: px(ICON_SIZE), height: px(ICON_SIZE) }}
            >
              <DesktopIcon kind={item.kind} />
            </span>
            <span
              className={cn(
                "line-clamp-2 rounded-[0.3em] px-[0.3em] text-center leading-[1.25] font-medium break-all text-white",
                isSelected ? "bg-[#2463D1]" : "[text-shadow:0_1px_2px_rgb(0_0_0/0.7)]",
              )}
              style={{ fontSize: px(TEXT_SIZE), maxWidth: px(r.label.w + 2), marginTop: px(4) }}
            >
              {item.name}
            </span>
          </button>
        );
      })}

      {/* Show icon outlines */}
      {outlines &&
        items.map((item) => (
          <span
            key={`outline-${item.id}`}
            className="pointer-events-none absolute border border-red-500"
            style={box(iconRects(item, measure).bounds)}
          />
        ))}
    </section>
  );
}

function AtollGlyph() {
  return (
    <svg viewBox="0 0 16 16" aria-hidden="true" className="size-[1.1em]">
      <circle cx="8" cy="8" r="6.2" fill="none" stroke="currentColor" strokeWidth="1.6" />
      <path d="M5 9.5c1.2-2.6 4.6-2.6 6 0" fill="none" stroke="currentColor" strokeWidth="1.6" />
    </svg>
  );
}
