import { Button } from "@ui-sdk/react/button";
import { Field, FieldLabel } from "@ui-sdk/react/field";
import { Radio, RadioGroup } from "@ui-sdk/react/radio";
import {
  Slider as SliderRoot,
  SliderControl,
  SliderIndicator,
  SliderThumb,
  SliderTrack,
  SliderValue,
} from "@ui-sdk/react/slider";
import { Switch as SwitchRoot, SwitchThumb } from "@ui-sdk/react/switch";
import { Toggle } from "@ui-sdk/react/toggle";

import { buttonVariants } from "@/components/ui/button";
import {
  contrastRatio,
  dominantPhase,
  lighting,
  paletteForLighting,
  rgbToHex,
  sunTimes,
  WHITE,
} from "@/lib/atoll/color";
import { cleanUp, folderName, freeSpot, initialItems, makeMess, newId } from "@/lib/atoll/desktop";
import { clutterTide, minimumDistance, pixelCell } from "@/lib/atoll/terrain";
import {
  GENERATOR_LABEL,
  THEMES,
  themeById,
  VISITOR_LABEL,
  type DecorationKind,
  type GeneratorKind,
} from "@/lib/atoll/themes";
import { cn } from "@/lib/utils";

import { formatClock } from "./format";
import { play, playStep } from "./sounds";
import { followClock, setSettings, setState, useAtoll } from "./store";

// Swatches are SVG fills: the CSP allows style attributes, but fills keep the
// server markup free of them.

const MAX_ITEMS = 90;
const INITIAL_COUNT = initialItems(1280, 800).length;
const pt = (v: number) => `${Math.round(v)} pt`;
const percent = (v: number) => `${Math.round(v)}%`;
const button = buttonVariants();

// MARK: - Primitives

function Slider({
  label,
  value,
  min,
  max,
  step = 1,
  format,
  onChange,
  disabled = false,
}: {
  label: string;
  value: number;
  min: number;
  max: number;
  step?: number;
  format: (v: number) => string;
  onChange: (v: number) => void;
  disabled?: boolean;
}) {
  return (
    <Field>
      <SliderRoot
        value={value}
        min={min}
        max={max}
        step={step}
        disabled={disabled}
        format={format}
        onValueChange={(next) => {
          onChange(next);
          playStep();
        }}
        className="grid data-disabled:opacity-50"
      >
        <div className="flex items-baseline justify-between gap-4 text-sm">
          <FieldLabel className="text-foreground">{label}</FieldLabel>
          <SliderValue className="text-muted-foreground tabular-nums" />
        </div>
        {/* 44 px of control around a thin track: easy to catch with a thumb. */}
        <SliderControl className="flex h-11 cursor-pointer touch-pan-y items-center data-disabled:cursor-not-allowed">
          <SliderTrack className="relative h-1.5 w-full rounded-full bg-neutral-200 dark:bg-neutral-800">
            <SliderIndicator className="h-full rounded-full bg-primary" />
            <SliderThumb className="top-1/2 size-5 -translate-x-1/2 -translate-y-1/2 rounded-full bg-white shadow-[0_1px_3px_rgb(0_0_0/0.3),0_0_0_0.5px_rgb(0_0_0/0.12)] outline-ring transition-[scale] duration-150 ease-out has-focus-visible:outline-2 has-focus-visible:outline-offset-2 data-dragging:scale-110 motion-reduce:transition-none" />
          </SliderTrack>
        </SliderControl>
      </SliderRoot>
    </Field>
  );
}

function Switch({
  label,
  checked,
  onChange,
  disabled = false,
}: {
  label: string;
  checked: boolean;
  onChange: (v: boolean) => void;
  disabled?: boolean;
}) {
  return (
    <label className="group flex min-h-12 cursor-pointer items-center justify-between gap-4 text-sm has-data-disabled:cursor-not-allowed has-data-disabled:opacity-50">
      {label}
      <SwitchRoot
        checked={checked}
        disabled={disabled}
        onCheckedChange={(next) => {
          onChange(next);
          play(next ? "on" : "off");
        }}
        className="relative inline-flex h-6 w-10 shrink-0 items-center rounded-full bg-neutral-300 focus-ring transition-[background-color,scale] duration-150 ease-out group-active:scale-95 motion-reduce:transition-none motion-reduce:group-active:scale-100 dark:bg-neutral-700 data-checked:bg-primary"
      >
        <SwitchThumb className="size-5 translate-x-0.5 rounded-full bg-white shadow-sm transition-transform duration-200 ease-(--control-ease) motion-reduce:transition-none rtl:-translate-x-0.5 data-checked:translate-x-[1.125rem] rtl:data-checked:-translate-x-[1.125rem]" />
      </SwitchRoot>
    </label>
  );
}

function Note({ children }: { children: React.ReactNode }) {
  return <p className="text-sm text-muted-foreground">{children}</p>;
}

/** 24 px outer radius = 8 px control radius + 16 px padding, so corners nest. */
function Panel({ children }: { children: React.ReactNode }) {
  return <div className="grid gap-4 rounded-xl border border-border p-4">{children}</div>;
}

function Swatch({ colors }: { colors: string[] }) {
  return (
    <svg
      viewBox={`0 0 ${colors.length} 1`}
      preserveAspectRatio="none"
      aria-hidden="true"
      className="h-5 w-8 shrink-0 rounded-sm"
    >
      {colors.map((c, i) => (
        <rect key={c} x={i} width="1" height="1" fill={c} />
      ))}
    </svg>
  );
}

// MARK: - Desktop

function addFolder() {
  setState((s) => {
    const spot = freeSpot(s.items, s.screen.w, s.screen.h);
    const folder = {
      id: newId("folder"),
      name: folderName(s.items),
      kind: "folder" as const,
      ...spot,
    };
    return { items: [...s.items, folder], selected: folder.id };
  });
  play("appear");
}

function makeAMess() {
  setState((s) => ({
    items: [
      ...s.items,
      ...makeMess(
        Math.min(24, MAX_ITEMS - s.items.length),
        s.screen.w,
        s.screen.h,
        Date.now() >>> 0,
      ),
    ],
  }));
  play("land");
}

function cleanUpDesktop() {
  setState((s) => ({ items: cleanUp(s.items, s.screen.w, s.screen.h) }));
  play("land");
}

function resetDesktop() {
  setState((s) => ({ items: initialItems(s.screen.w, s.screen.h), selected: null }));
  play("tap");
}

export function DesktopControls() {
  const count = useAtoll((s) => s.items.length);
  const ready = useAtoll((s) => s.ready);
  const tide = clutterTide(count);
  return (
    <Panel>
      <div className="grid grid-cols-2 gap-2">
        <Button className={button} onClick={addFolder} disabled={!ready || count >= MAX_ITEMS}>
          New folder
        </Button>
        <Button className={button} onClick={cleanUpDesktop} disabled={!ready}>
          Clean up
        </Button>
        <Button className={button} onClick={makeAMess} disabled={!ready || count >= MAX_ITEMS}>
          Make a mess
        </Button>
        <Button className={button} onClick={resetDesktop} disabled={!ready}>
          Reset
        </Button>
      </div>
      <Note>
        <span className="text-foreground tabular-nums">{ready ? count : INITIAL_COUNT}</span> items
        on the desktop.{" "}
        {tide === 0
          ? "Past 10, the shallows start to widen."
          : `The clutter tide has widened the shallows by ${tide} pt.`}
      </Note>
    </Panel>
  );
}

// MARK: - Themes

const GROUPS: GeneratorKind[] = ["shore", "canopy", "clearing"];

const LIST = new Intl.ListFormat("en", { type: "conjunction" });

const SCENERY_LABEL: Record<DecorationKind, string> = {
  rock: "rocks",
  lilyPad: "lily pads",
  iceberg: "icebergs",
  coral: "coral",
  flower: "flowers",
  cactus: "cacti",
  palm: "palms",
  reed: "reeds",
  yarn: "yarn",
  pawPrints: "paw prints",
};

export function ThemePicker() {
  const themeId = useAtoll((s) => s.themeId);
  const theme = themeById(themeId);
  return (
    <Panel>
      <RadioGroup
        value={themeId}
        onValueChange={(next) => {
          if (!next) return;
          // A theme without a visitor has nothing to steer.
          setState((s) => ({ themeId: next, helm: s.helm && Boolean(themeById(next).visitor) }));
          play("select");
        }}
        aria-label="Theme"
        loop
        className="grid gap-4"
      >
        {GROUPS.map((g) => (
          <div key={g} className="grid gap-2">
            <p aria-hidden="true" className="text-sm text-muted-foreground">
              {GENERATOR_LABEL[g]}
            </p>
            <div className="grid grid-cols-2 gap-2">
              {THEMES.filter((t) => t.generator === g).map((t) => (
                <label
                  key={t.id}
                  className="flex min-h-12 cursor-pointer items-center gap-3 rounded-md border border-border px-3 text-sm text-muted-foreground transition-[color,background-color,border-color,scale] duration-150 ease-out select-none hover:border-foreground/25 hover:text-foreground active:scale-[0.97] has-focus-visible:outline-2 has-focus-visible:outline-offset-2 has-focus-visible:outline-ring has-data-checked:border-foreground/40 has-data-checked:bg-muted has-data-checked:text-foreground motion-reduce:transition-none motion-reduce:active:scale-100"
                >
                  <Radio value={t.id} className="sr-only" />
                  <Swatch colors={[t.palette.plate, t.palette.near, t.palette.far]} />
                  {t.name}
                  <span className="sr-only">, {GENERATOR_LABEL[t.generator]}</span>
                </label>
              ))}
            </div>
          </div>
        ))}
      </RadioGroup>
      <Note>
        {theme.name}: {GENERATOR_LABEL[theme.generator].toLowerCase()} generator
        {theme.visitor ? `, visited by ${VISITOR_LABEL[theme.visitor]}` : ""}
        {theme.decorations.length > 0
          ? `, with ${LIST.format(theme.decorations.map((d) => SCENERY_LABEL[d]))}`
          : ""}
        .
      </Note>
    </Panel>
  );
}

// MARK: - Shape

export function ShapeControls() {
  const themeId = useAtoll((s) => s.themeId);
  const settings = useAtoll((s) => s.settings);
  const theme = themeById(themeId);
  const amplitude =
    theme.generator === "shore" ? settings.winding * 0.24 : theme.generator === "clearing" ? 14 : 8;
  const floor = minimumDistance(amplitude, theme.bands, pixelCell(settings));
  const requested = theme.generator === "canopy" ? settings.cloudSize : settings.distance;
  return (
    <Panel>
      {theme.generator === "canopy" ? (
        <>
          <Slider
            label="Cloud size"
            value={settings.cloudSize}
            min={32}
            max={160}
            format={pt}
            onChange={(cloudSize) => setSettings({ cloudSize })}
          />
          <Slider
            label="Clouds over the meadow"
            value={settings.cloudCover}
            min={0}
            max={100}
            format={percent}
            onChange={(cloudCover) => setSettings({ cloudCover })}
          />
        </>
      ) : (
        <>
          <Slider
            label="Distance from icons"
            value={settings.distance}
            min={32}
            max={160}
            format={pt}
            onChange={(distance) => setSettings({ distance })}
          />
          <Slider
            label="Winding coast"
            value={settings.winding}
            min={0}
            max={100}
            format={(v) => String(Math.round(v))}
            onChange={(winding) => setSettings({ winding })}
            disabled={theme.generator !== "shore"}
          />
        </>
      )}
      <Note>
        Never closer than <span className="text-foreground tabular-nums">{pt(floor)}</span>, so
        every label keeps 12 pt of dry ground around it.
        {requested < floor ? " The slider asks for less, so Atoll holds the line." : ""}
      </Note>
    </Panel>
  );
}

// MARK: - Isometric

const VIEWS = [
  { id: "flat", label: "Flat" },
  { id: "iso", label: "Isometric" },
] as const;

export function IsoControls() {
  const themeId = useAtoll((s) => s.themeId);
  const settings = useAtoll((s) => s.settings);
  const theme = themeById(themeId);
  const what =
    theme.generator === "canopy" ? "Cloud" : theme.generator === "clearing" ? "Tree" : "Cliff";
  return (
    <Panel>
      <RadioGroup
        value={settings.iso ? "iso" : "flat"}
        onValueChange={(next) => {
          if (!next) return;
          setSettings({ iso: next === "iso" });
          play("select");
        }}
        aria-label="View"
        loop
        className="grid grid-cols-2 gap-2"
      >
        {VIEWS.map((v) => (
          <label
            key={v.id}
            className="flex min-h-12 cursor-pointer items-center justify-center rounded-md border border-border px-3 text-sm text-muted-foreground transition-[color,background-color,border-color,scale] duration-150 ease-out select-none hover:border-foreground/25 hover:text-foreground active:scale-[0.97] has-focus-visible:outline-2 has-focus-visible:outline-offset-2 has-focus-visible:outline-ring has-data-checked:border-foreground/40 has-data-checked:bg-muted has-data-checked:text-foreground motion-reduce:transition-none motion-reduce:active:scale-100"
          >
            <Radio value={v.id} className="sr-only" />
            {v.label}
          </label>
        ))}
      </RadioGroup>
      <Slider
        label={`${what} height`}
        value={settings.height}
        min={8}
        max={32}
        format={pt}
        onChange={(height) => setSettings({ height })}
        disabled={!settings.iso}
      />
      <Note>
        {settings.iso
          ? `${what}s stand ${pt(settings.height)} tall, and every visitor is a little model.`
          : "Switch to Isometric to raise the land."}
      </Note>
    </Panel>
  );
}

// MARK: - Time of day

const PHASE_LABEL = { dawn: "Dawn", day: "Day", dusk: "Dusk", night: "Night" } as const;

export function TimeControls() {
  const light = useAtoll((s) => s.light);
  const day = useAtoll((s) => s.day);
  const { sunrise, sunset } = sunTimes(day);
  const presets = [
    ["Dawn", sunrise - 30],
    ["Noon", 12 * 60 + 30],
    ["Dusk", sunset - 20],
    ["Night", 23 * 60],
  ] as const;
  return (
    <Panel>
      <Slider
        label="Time"
        value={light.minutes}
        min={0}
        max={1439}
        step={5}
        format={(v) => `${formatClock(v)} · ${PHASE_LABEL[dominantPhase(lighting(v, day))]}`}
        onChange={(minutes) => setState({ light: { mode: "manual", minutes } })}
      />
      <div className="grid grid-cols-4 gap-2">
        {presets.map(([name, m]) => (
          <Button
            key={name}
            className={buttonVariants({ size: "sm" })}
            onClick={() => {
              setState({ light: { mode: "manual", minutes: Math.round(m) } });
              play("select");
            }}
          >
            {name}
          </Button>
        ))}
      </div>
      <Switch
        label="Follow the clock"
        checked={light.mode === "clock"}
        onChange={(on) => (on ? followClock() : setState({ light: { ...light, mode: "manual" } }))}
      />
      <Note>
        Today the sun rises at {formatClock(sunrise)} and sets at {formatClock(sunset)}. At night,
        move the pointer over open ground in Meadow or Forest to wake the fireflies.
      </Note>
    </Panel>
  );
}

// MARK: - Pixel art

export function PixelControls() {
  const settings = useAtoll((s) => s.settings);
  return (
    <Panel>
      <Switch
        label="Pixel art"
        checked={settings.pixelArt}
        onChange={(pixelArt) => setSettings({ pixelArt })}
      />
      <Slider
        label="Pixel size"
        value={settings.pixelSize}
        min={2}
        max={8}
        format={pt}
        onChange={(pixelSize) => setSettings({ pixelSize })}
        disabled={!settings.pixelArt}
      />
    </Panel>
  );
}

// MARK: - Visitors

export function VisitorControls() {
  const themeId = useAtoll((s) => s.themeId);
  const visitors = useAtoll((s) => s.settings.visitors);
  const helm = useAtoll((s) => s.helm);
  const theme = themeById(themeId);
  const canSteer = Boolean(theme.visitor) && visitors;
  return (
    <Panel>
      <Switch
        label="Ambient visitors"
        checked={visitors}
        onChange={(on) =>
          setState((s) => ({ settings: { ...s.settings, visitors: on }, helm: on && s.helm }))
        }
      />
      <Toggle
        pressed={helm}
        onPressedChange={(next) => {
          setState({ helm: next });
          play(next ? "appear" : "off");
        }}
        disabled={!canSteer && !helm}
        className={cn(
          button,
          "data-pressed:border-primary data-pressed:bg-primary data-pressed:text-primary-foreground",
        )}
      >
        Take the helm
      </Toggle>
      <Note>
        {theme.visitor
          ? helm
            ? `Steer ${VISITOR_LABEL[theme.visitor]} with the arrow keys, or press and hold on the desktop to head for that spot. Land is solid. Escape lets go.`
            : `${theme.name} has ${VISITOR_LABEL[theme.visitor]}. Take the helm to steer it.`
          : `${theme.name} has no visitor. Try Beach, Ocean or Koi Pond.`}
      </Note>
    </Panel>
  );
}

// MARK: - Legibility

export function LegibilityControls() {
  const themeId = useAtoll((s) => s.themeId);
  const minutes = useAtoll((s) => s.light.minutes);
  const day = useAtoll((s) => s.day);
  const brightness = useAtoll((s) => s.settings.brightness);
  const outlines = useAtoll((s) => s.outlines);
  const theme = themeById(themeId);
  const palette = paletteForLighting(theme, lighting(minutes, day));
  const ratio = contrastRatio(palette.plate, WHITE);
  return (
    <Panel>
      <div className="flex items-center gap-4">
        <svg viewBox="0 0 96 48" aria-hidden="true" className="h-12 w-24 shrink-0 rounded-md">
          <rect width="96" height="48" fill={rgbToHex(palette.plate)} />
          <text x="48" y="29" textAnchor="middle" fontSize="13" fontWeight="500" fill="#fff">
            notes.md
          </text>
        </svg>
        <p className="text-sm">
          <span className="block font-pixel text-2xl text-foreground tabular-nums">
            {ratio.toFixed(2)}:1
          </span>
          <span className="text-muted-foreground">white label on this plate, right now</span>
        </p>
      </div>
      <Slider
        label="Wallpaper brightness"
        value={brightness}
        min={40}
        max={100}
        format={percent}
        onChange={(v) => setSettings({ brightness: v })}
      />
      <Switch
        label="Show icon outlines"
        checked={outlines}
        onChange={(on) => setState({ outlines: on })}
      />
    </Panel>
  );
}

// MARK: - Named islands

export function IslandControls() {
  const named = useAtoll((s) => s.namedIslands);
  const generator = useAtoll((s) => themeById(s.themeId).generator);
  return (
    <Panel>
      <Switch
        label="Name islands after their folder"
        checked={named}
        onChange={(on) => setState({ namedIslands: on })}
      />
      <Note>
        {generator === "shore"
          ? "Drag a folder off on its own and its name appears in the water beside it."
          : "Islands need water: pick a Shore theme to see names."}
      </Note>
    </Panel>
  );
}
