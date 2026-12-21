import { useCallback, useEffect, useMemo, useRef, useState } from "react";

import { DesktopIcon } from "@/components/atoll/DesktopIcon";
import { golden, lighting, nightness, paletteForLighting } from "@/lib/atoll/color";
import { iconRects, ICON_SIZE, TEXT_SIZE, type DesktopItem } from "@/lib/atoll/desktop";
import { AtollEngine, type DesktopRect } from "@/lib/atoll/engine";
import {
  BAND_RANGES,
  DECORATIONS,
  GENERATORS,
  isLegible,
  LAB_SCREEN,
  PALETTE_KEYS,
  parseThemeFile,
  plateContrast,
  PRIORITIES,
  randomSeed,
  seededItems,
  shareLink,
  STYLES,
  THEME_ID,
  themeJSON,
  VISITORS,
  type LabConfig,
} from "@/lib/atoll/lab";
import { DEFAULT_SETTINGS, type ThemeSettings } from "@/lib/atoll/terrain";
import { THEMES, themeById, type Bands, type PaletteHex } from "@/lib/atoll/themes";
import { cn } from "@/lib/utils";

/** Midsummer: the longest day, so the time slider reaches every phase. */
const LAB_DAY = 172;
const MAX_PIXELS = 3_200_000;
const LABEL_FONT = `${TEXT_SIZE}px -apple-system, BlinkMacSystemFont, "Inter", system-ui, sans-serif`;

let measureCtx: CanvasRenderingContext2D | null = null;
function measure(text: string): number {
  measureCtx ??= document.createElement("canvas").getContext("2d");
  if (!measureCtx) return text.length * 6.5;
  measureCtx.font = LABEL_FONT;
  return measureCtx.measureText(text).width;
}

const toRects = (items: DesktopItem[]): DesktopRect[] =>
  items.map((it) => ({
    id: it.id,
    rect: iconRects(it, measure).bounds,
    name: it.name,
    folder: it.kind === "folder",
  }));

/** Settings knobs with the app's tested bounds (Atoll/Core/Theme.swift SettingKey.range). */
const SETTING_RANGES = {
  brightness: { min: 40, max: 100, step: 1, unit: "%" },
  distance: { min: 32, max: 160, step: 1, unit: " pt" },
  winding: { min: 0, max: 100, step: 1, unit: "" },
  cloudSize: { min: 32, max: 160, step: 1, unit: " pt" },
  cloudCover: { min: 0, max: 100, step: 1, unit: "%" },
  pixelSize: { min: 2, max: 8, step: 1, unit: " pt" },
  height: { min: 8, max: 32, step: 1, unit: " pt" },
} as const satisfies Partial<Record<keyof ThemeSettings, object>>;

const initialConfig = (): LabConfig => ({
  theme: structuredClone(themeById("beach")),
  settings: { ...DEFAULT_SETTINGS },
  seed: 1,
  itemCount: 9,
  minutes: 12 * 60,
});

interface Saved {
  file: string;
  config: LabConfig;
}

/** A saved file's config, checked and filled with defaults, or null. */
function readSaved(v: unknown): LabConfig | null {
  if (typeof v !== "object" || v === null) return null;
  const c = v as Partial<LabConfig>;
  const theme = parseThemeFile(c.theme);
  if (!theme || !Number.isInteger(c.seed)) return null;
  return {
    theme,
    settings: { ...DEFAULT_SETTINGS, ...c.settings },
    seed: c.seed!,
    itemCount: typeof c.itemCount === "number" ? c.itemCount : 9,
    minutes: typeof c.minutes === "number" ? c.minutes : 720,
  };
}

/** Saved configs from the dev server, newest file names last. */
async function loadSaved(): Promise<Saved[]> {
  const res = await fetch("/api/lab/list");
  if (!res.ok) return [];
  const body = (await res.json()) as { configs: { file: string; config: unknown }[] };
  return body.configs.flatMap(({ file, config }) => {
    const parsed = readSaved(config);
    return parsed ? [{ file, config: parsed }] : [];
  });
}

const clock = (m: number) =>
  `${String(Math.floor(m / 60)).padStart(2, "0")}:${String(Math.round(m % 60)).padStart(2, "0")}`;

export default function SceneLab() {
  const [config, setConfig] = useState<LabConfig>(initialConfig);
  const [ptScale, setPtScale] = useState(0.6);
  const [saved, setSaved] = useState<Saved[]>([]);
  const [status, setStatus] = useState<{ text: string; error?: boolean } | null>(null);
  const engineRef = useRef<AtollEngine | null>(null);
  /** What the engine last drew, so each change sends only what moved. */
  const last = useRef<{ config: LabConfig; items: DesktopItem[] } | null>(null);
  const [engineReady, setEngineReady] = useState(false);
  const [webglFailed, setWebglFailed] = useState(false);

  const { theme, settings, seed, itemCount, minutes } = config;
  const items = useMemo(
    () => seededItems(seed, itemCount, LAB_SCREEN.w, LAB_SCREEN.h),
    [seed, itemCount],
  );
  const contrast = plateContrast(theme);
  const legible = isLegible(theme);
  const idOk = THEME_ID.test(theme.id);

  const patch = (p: Partial<LabConfig>) => setConfig((c) => ({ ...c, ...p }));
  const patchTheme = (p: Partial<LabConfig["theme"]>) =>
    setConfig((c) => ({ ...c, theme: { ...c.theme, ...p } }));
  const patchSettings = (p: Partial<ThemeSettings>) =>
    setConfig((c) => ({ ...c, settings: { ...c.settings, ...p } }));

  // Engine lifetime and sizing, tied to the canvas element. The pretend screen
  // is always LAB_SCREEN points.
  const attachCanvas = useCallback((canvas: HTMLCanvasElement | null) => {
    const frame = canvas?.parentElement;
    if (!canvas || !frame) return;
    let engine: AtollEngine;
    try {
      engine = new AtollEngine(canvas);
    } catch {
      setWebglFailed(true);
      return;
    }
    engineRef.current = engine;
    engine.onFirstFrame = () => {
      canvas.dataset.drawn = "";
    };
    const resize = () => {
      const w = frame.clientWidth;
      const h = frame.clientHeight;
      if (w < 2 || h < 2) return;
      const scale = w / LAB_SCREEN.w;
      let dpr = Math.min(devicePixelRatio || 1, 2);
      if (w * h * dpr * dpr > MAX_PIXELS) dpr = Math.sqrt(MAX_PIXELS / (w * h));
      engine.resize(w, h, scale, dpr);
      setPtScale(scale);
    };
    const ro = new ResizeObserver(resize);
    ro.observe(frame);
    resize();
    setEngineReady(true);
    return () => {
      ro.disconnect();
      engine.destroy();
      engineRef.current = null;
      last.current = null;
      setEngineReady(false);
    };
  }, []);

  // Theme, settings and light: everything redraws live as a knob moves.
  useEffect(() => {
    const engine = engineRef.current;
    if (!engine || !engineReady) return;
    const prev = last.current;
    const light = lighting(config.minutes, LAB_DAY);
    const palette = paletteForLighting(config.theme, light);
    if (!prev || prev.config.theme !== config.theme) {
      engine.setTheme(config.theme, config.settings, palette);
      if (prev && prev.config.theme.visitor !== config.theme.visitor) engine.respawnVisitors();
      if (prev && prev.config.theme.decorations !== config.theme.decorations) engine.placeScenery();
    } else if (prev.config.settings !== config.settings) {
      engine.setSettings(config.settings);
    }
    if (!prev || prev.items !== items) engine.setRects(toRects(items), false);
    engine.setLight(palette, nightness(light), golden(light));
    engine.setActive(true);
    last.current = { config, items };
  }, [config, items, engineReady]);

  const refreshSaved = () =>
    loadSaved().then(setSaved, () => {
      setSaved([]);
    });
  useEffect(() => {
    let alive = true;
    loadSaved().then(
      (list) => alive && setSaved(list),
      () => undefined,
    );
    return () => {
      alive = false;
    };
  }, []);

  const copy = async (text: string, what: string) => {
    try {
      await navigator.clipboard.writeText(text);
      setStatus({ text: `Copied ${what}.` });
    } catch {
      setStatus({ text: `Couldn't copy ${what}.`, error: true });
    }
  };

  const save = async () => {
    const file = themeJSON(theme);
    try {
      const res = await fetch("/api/lab/save", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ themeFile: file, config }),
      });
      const body = (await res.json()) as { theme?: string; config?: string; error?: string };
      if (!res.ok) {
        setStatus({ text: body.error ?? `Save failed (${res.status}).`, error: true });
        return;
      }
      await navigator.clipboard.writeText(file).catch(() => undefined);
      setStatus({ text: `Saved ${body.theme} and ${body.config}. Theme JSON copied.` });
      await refreshSaved();
    } catch (error) {
      setStatus({ text: `Save failed: ${String(error)}`, error: true });
    }
  };

  const px = (v: number) => `${v * ptScale}px`;

  return (
    <div className="grid gap-4 lg:grid-cols-[minmax(0,1fr)_340px]">
      <div className="flex min-w-0 flex-col gap-3">
        <div className="flex flex-wrap items-baseline justify-between gap-2">
          <h1 className="text-xl font-semibold">Scene Lab</h1>
          <p className="text-sm text-muted-foreground">
            Click the canvas for a new desktop, move the knobs to tweak, save to keep.
          </p>
        </div>
        <div className="relative aspect-[1440/900] w-full overflow-hidden rounded-lg bg-[#1FA2B5] select-none">
          <canvas
            ref={attachCanvas}
            className="pointer-events-none absolute inset-0 size-full opacity-0 transition-opacity duration-300 data-drawn:opacity-100"
          />
          {webglFailed && (
            <p className="absolute inset-0 grid place-items-center text-sm text-white">
              This browser can't run WebGL2.
            </p>
          )}
          {items.map((item) => {
            const r = iconRects(item, measure);
            return (
              <div
                key={item.id}
                aria-hidden="true"
                className="pointer-events-none absolute flex flex-col items-center"
                style={{
                  left: px(item.x - ICON_SIZE),
                  top: px(r.image.y),
                  width: px(ICON_SIZE * 2),
                }}
              >
                <span
                  className="block p-[3%]"
                  style={{ width: px(ICON_SIZE), height: px(ICON_SIZE) }}
                >
                  <DesktopIcon kind={item.kind} />
                </span>
                <span
                  className="line-clamp-2 text-center leading-[1.25] font-medium break-all text-white [text-shadow:0_1px_2px_rgb(0_0_0/0.7)]"
                  style={{ fontSize: px(TEXT_SIZE), maxWidth: px(r.label.w + 2), marginTop: px(4) }}
                >
                  {item.name}
                </span>
              </div>
            );
          })}
          <button
            type="button"
            aria-label={`New desktop. Seed ${seed}.`}
            className="absolute inset-0 cursor-pointer rounded-[inherit] outline-none focus-visible:ring-2 focus-visible:ring-white focus-visible:ring-inset"
            onClick={() => patch({ seed: randomSeed() })}
          />
        </div>
        <div className="flex flex-wrap items-center gap-x-4 gap-y-2 text-sm">
          <label className="flex items-center gap-2">
            Seed
            <input
              type="number"
              className="w-32 rounded border border-border bg-transparent px-2 py-1 tabular-nums"
              value={seed}
              min={0}
              onChange={(e) =>
                patch({ seed: Math.max(0, Math.floor(Number(e.target.value))) >>> 0 })
              }
            />
          </label>
          <span className={cn("tabular-nums", legible ? "text-muted-foreground" : "text-red-600")}>
            Plate contrast {contrast.toFixed(2)}:1 {legible ? "✓" : "below 4.5:1"}
          </span>
          <div className="ml-auto flex flex-wrap gap-2">
            <button
              type="button"
              className="rounded-md bg-foreground px-3 py-1.5 font-medium text-background disabled:opacity-40"
              disabled={!legible || !idOk}
              onClick={() => void save()}
            >
              Save
            </button>
            <button
              type="button"
              className="rounded-md border border-border px-3 py-1.5"
              onClick={() => void copy(themeJSON(theme), "theme JSON")}
            >
              Copy theme JSON
            </button>
            <button
              type="button"
              className="rounded-md border border-border px-3 py-1.5"
              onClick={() => void copy(shareLink(theme), "atoll:// link")}
            >
              Copy atoll:// link
            </button>
          </div>
        </div>
        {status && (
          <output
            className={cn(
              "text-sm break-all",
              status.error ? "text-red-600" : "text-muted-foreground",
            )}
          >
            {status.text}
          </output>
        )}
        <section aria-label="Saved configs" className="flex flex-col gap-2">
          <h2 className="text-sm font-medium">Saved</h2>
          {saved.length === 0 ? (
            <p className="text-sm text-muted-foreground">Nothing saved yet.</p>
          ) : (
            <ul className="flex gap-2 overflow-x-auto pb-1">
              {saved.map((s) => (
                <li key={s.file}>
                  <button
                    type="button"
                    title={s.file}
                    className="flex shrink-0 flex-col items-start gap-1 rounded-md border border-border p-2 text-left text-xs hover:bg-muted"
                    onClick={() => setConfig(structuredClone(s.config))}
                  >
                    <span className="flex">
                      {(["plate", "edge", "near", "far", "shadow"] as const).map((k) => (
                        <span
                          key={k}
                          className="size-4"
                          style={{ background: s.config.theme.palette[k] }}
                        />
                      ))}
                    </span>
                    <span className="font-medium">{s.config.theme.name}</span>
                    <span className="text-muted-foreground tabular-nums">seed {s.config.seed}</span>
                  </button>
                </li>
              ))}
            </ul>
          )}
        </section>
      </div>

      <aside
        aria-label="Knobs"
        className="flex max-h-[calc(100vh-6rem)] flex-col gap-4 overflow-y-auto rounded-lg border border-border p-4 text-sm lg:sticky lg:top-20"
      >
        <Group title="Scene">
          <Field label="Start from">
            <select
              className={input}
              value=""
              onChange={(e) => {
                if (e.target.value) patch({ theme: structuredClone(themeById(e.target.value)) });
              }}
            >
              <option value="">Load a preset…</option>
              {THEMES.map((t) => (
                <option key={t.id} value={t.id}>
                  {t.name}
                </option>
              ))}
            </select>
          </Field>
          <Field label="Id">
            <input
              className={cn(input, !idOk && "border-red-600")}
              value={theme.id}
              onChange={(e) => patchTheme({ id: e.target.value.toLowerCase() })}
            />
          </Field>
          <Field label="Name">
            <input
              className={input}
              value={theme.name}
              onChange={(e) => patchTheme({ name: e.target.value })}
            />
          </Field>
          <Field label="Generator">
            <Select
              value={theme.generator}
              options={GENERATORS}
              onChange={(generator) => patchTheme({ generator })}
            />
          </Field>
          <Field label="Style">
            <Select
              value={theme.style}
              options={STYLES}
              onChange={(style) => patchTheme({ style })}
            />
          </Field>
          <Field label="Priority">
            <Select
              value={theme.priority}
              options={PRIORITIES}
              onChange={(priority) => patchTheme({ priority })}
            />
          </Field>
          <Field label="Visitor">
            <select
              className={input}
              value={theme.visitor ?? ""}
              onChange={(e) => {
                const { visitor: _, ...rest } = theme;
                const v = VISITORS.find((k) => k === e.target.value);
                patch({ theme: v ? { ...rest, visitor: v } : rest });
              }}
            >
              <option value="">None</option>
              {VISITORS.map((v) => (
                <option key={v} value={v}>
                  {v}
                </option>
              ))}
            </select>
          </Field>
          <fieldset className="flex flex-wrap gap-1.5">
            <legend className="mb-1 text-muted-foreground">Decorations</legend>
            {DECORATIONS.map((d) => {
              const on = theme.decorations.includes(d);
              return (
                <button
                  key={d}
                  type="button"
                  aria-pressed={on}
                  className={cn(
                    "rounded-full border px-2 py-0.5 text-xs",
                    on ? "border-foreground bg-foreground text-background" : "border-border",
                  )}
                  onClick={() =>
                    patchTheme({
                      decorations: on
                        ? theme.decorations.filter((x) => x !== d)
                        : DECORATIONS.filter((x) => x === d || theme.decorations.includes(x)),
                    })
                  }
                >
                  {d}
                </button>
              );
            })}
          </fieldset>
        </Group>

        <Group title="Day palette">
          <PaletteKnobs palette={theme.palette} onChange={(palette) => patchTheme({ palette })} />
        </Group>

        <Group title="Night palette">
          <label className="flex items-center gap-2">
            <input
              type="checkbox"
              checked={Boolean(theme.dusk)}
              onChange={(e) => {
                const { dusk: _, ...rest } = theme;
                patch({ theme: e.target.checked ? { ...rest, dusk: { ...theme.palette } } : rest });
              }}
            />
            Own night colours (otherwise relit from day)
          </label>
          {theme.dusk && (
            <PaletteKnobs palette={theme.dusk} onChange={(dusk) => patchTheme({ dusk })} />
          )}
        </Group>

        <Group title="Bands">
          {(Object.keys(BAND_RANGES) as (keyof Bands)[]).map((k) => (
            <Range
              key={k}
              label={k}
              value={theme.bands[k]}
              min={BAND_RANGES[k].min}
              max={BAND_RANGES[k].max}
              step={1}
              format={(v) => `${v} pt`}
              onChange={(v) => patchTheme({ bands: { ...theme.bands, [k]: v } })}
            />
          ))}
        </Group>

        <Group title="Settings">
          {(Object.keys(SETTING_RANGES) as (keyof typeof SETTING_RANGES)[]).map((k) => (
            <Range
              key={k}
              label={k}
              value={settings[k]}
              min={SETTING_RANGES[k].min}
              max={SETTING_RANGES[k].max}
              step={SETTING_RANGES[k].step}
              format={(v) => `${v}${SETTING_RANGES[k].unit}`}
              onChange={(v) => patchSettings({ [k]: v })}
            />
          ))}
          {(["visitors", "pixelArt", "iso"] as const).map((k) => (
            <label key={k} className="flex items-center gap-2">
              <input
                type="checkbox"
                checked={settings[k]}
                onChange={(e) => patchSettings({ [k]: e.target.checked })}
              />
              {k}
            </label>
          ))}
        </Group>

        <Group title="Desktop and light">
          <Range
            label="Time of day"
            value={minutes}
            min={0}
            max={1439}
            step={5}
            format={clock}
            onChange={(v) => patch({ minutes: v })}
          />
          <Range
            label="Items"
            value={itemCount}
            min={1}
            max={40}
            step={1}
            format={String}
            onChange={(v) => patch({ itemCount: v })}
          />
        </Group>
      </aside>
    </div>
  );
}

const input = "w-full rounded border border-border bg-transparent px-2 py-1";

function Group({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <section className="flex flex-col gap-2">
      <h2 className="font-medium">{title}</h2>
      {children}
    </section>
  );
}

function Field({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <label className="grid grid-cols-[88px_1fr] items-center gap-2">
      <span className="text-muted-foreground">{label}</span>
      {children}
    </label>
  );
}

function Select<T extends string>({
  value,
  options,
  onChange,
}: {
  value: T;
  options: readonly T[];
  onChange: (v: T) => void;
}) {
  return (
    <select
      className={input}
      value={value}
      onChange={(e) => {
        const v = options.find((o) => o === e.target.value);
        if (v) onChange(v);
      }}
    >
      {options.map((o) => (
        <option key={o} value={o}>
          {o}
        </option>
      ))}
    </select>
  );
}

function Range({
  label,
  value,
  min,
  max,
  step,
  format,
  onChange,
}: {
  label: string;
  value: number;
  min: number;
  max: number;
  step: number;
  format: (v: number) => string;
  onChange: (v: number) => void;
}) {
  return (
    <label className="grid grid-cols-[88px_1fr_56px] items-center gap-2">
      <span className="text-muted-foreground">{label}</span>
      <input
        type="range"
        min={min}
        max={max}
        step={step}
        value={value}
        onChange={(e) => onChange(Number(e.target.value))}
      />
      <span className="text-right tabular-nums">{format(value)}</span>
    </label>
  );
}

const HEX = /^#[0-9a-f]{6}$/i;

function PaletteKnobs({
  palette,
  onChange,
}: {
  palette: PaletteHex;
  onChange: (p: PaletteHex) => void;
}) {
  return (
    <div className="flex flex-col gap-1.5">
      {PALETTE_KEYS.map((k) => (
        <ColorRow
          key={k}
          label={k}
          value={palette[k]}
          onChange={(v) => onChange({ ...palette, [k]: v.toUpperCase() })}
        />
      ))}
    </div>
  );
}

function ColorRow({
  label,
  value,
  onChange,
}: {
  label: string;
  value: string;
  onChange: (v: string) => void;
}) {
  // The typed text while editing; the colour itself otherwise.
  const [draft, setDraft] = useState<string | null>(null);
  return (
    <div className="grid grid-cols-[88px_32px_1fr] items-center gap-2">
      <span className="text-muted-foreground">{label}</span>
      <input
        type="color"
        aria-label={`${label} colour`}
        className="h-7 w-8 cursor-pointer rounded border border-border bg-transparent"
        value={value.toLowerCase()}
        onChange={(e) => onChange(e.target.value)}
      />
      <input
        aria-label={`${label} hex`}
        className={cn(input, "font-mono uppercase")}
        value={draft ?? value}
        onBlur={() => setDraft(null)}
        onChange={(e) => {
          setDraft(e.target.value);
          if (HEX.test(e.target.value)) onChange(e.target.value);
        }}
      />
    </div>
  );
}
