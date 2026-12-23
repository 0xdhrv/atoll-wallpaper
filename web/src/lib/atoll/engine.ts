// The browser twin of Atoll/Render/TerrainScene.swift + HostRenderer: bakes the
// coast field, composites the landscape, draws visitors and scenery, and
// crossfades between themes. Geometry is in points; the GPU works in pixels.

import { TerrainAnimator } from "./animator";
import type { Palette } from "./color";
import type { ItemKind } from "./desktop";
import {
  clearingHeight,
  ISO_MODEL_HEIGHT,
  isoGround,
  isoHeights,
  isoParams,
  isoShape,
  isoSurface,
  isoTile,
  worldHeading,
} from "./iso";
import {
  clutterSwell,
  ferryPosition,
  isScreenshot,
  LANDMARK_ISO_HEIGHT,
  LANDMARK_SIZE,
  LANDMARK_SPRITE,
  mossSources,
  planDesktopFeatures,
  type DesktopFeatures,
  type MossSource,
} from "./landmarks";
import {
  BAKE_FRAG,
  COMPOSITE_FRAG,
  FULLSCREEN_VERT,
  ISO_BAKE_FRAG,
  MAX_MOSS,
  MAX_RIPPLES,
  MAX_SHAPES,
  PRESENT_FRAG,
  SPRITE_FRAG,
  SPRITE_VERT,
} from "./shaders";
import {
  distanceToRects,
  fieldValue,
  islandGroups,
  mulberry32,
  shapeFromRect,
  terrainParams,
  unionRect,
  type Point,
  type Rect,
  type TerrainParams,
  type TerrainShape,
  type ThemeSettings,
} from "./terrain";
import type { DecorationKind, ThemeDefinition, VisitorKind } from "./themes";
import {
  DECORATION_SIZE,
  placeDecorations,
  ROTATES,
  RULES,
  SPRITE_INDEX,
  spawnVisitors,
  steerVisitor,
  stepVisitor,
  VISITOR_SPRITE,
  type Decoration,
  type FieldSampler,
  type Visitor,
} from "./visitors";

interface Ripple {
  x: number;
  y: number;
  start: number;
  sign: number;
  base: number;
  speed: number;
  life: number;
  strength: number;
}

export interface DesktopRect {
  id: string;
  rect: Rect;
  name: string;
  folder: boolean;
  /** What Finder says it is: apps, disks and aliases get landmarks. */
  kind?: ItemKind;
  /** Last modified, milliseconds since the epoch: old files grow moss. */
  modified?: number | undefined;
}

export interface IslandLabel {
  text: string;
  x: number;
  y: number;
}

const GENERATOR_INDEX = { shore: 0, canopy: 1, clearing: 2 } as const;
const STYLE_INDEX = { painted: 0, ink: 1, dunes: 2 } as const;
const CROSSFADE = 0.6;
const STEAM_LIFE = 2.6;
const BOTTLE_DRIFT = 8;

type Program = { program: WebGLProgram; u: Record<string, WebGLUniformLocation | null> };

function compile(gl: WebGL2RenderingContext, vert: string, frag: string): Program {
  const make = (type: number, source: string) => {
    const shader = gl.createShader(type)!;
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) {
      throw new Error(gl.getShaderInfoLog(shader) ?? "shader compile failed");
    }
    return shader;
  };
  const program = gl.createProgram();
  gl.attachShader(program, make(gl.VERTEX_SHADER, vert));
  gl.attachShader(program, make(gl.FRAGMENT_SHADER, frag));
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
    throw new Error(gl.getProgramInfoLog(program) ?? "program link failed");
  }
  const u: Program["u"] = {};
  const count = gl.getProgramParameter(program, gl.ACTIVE_UNIFORMS) as number;
  for (let i = 0; i < count; i++) {
    const info = gl.getActiveUniform(program, i);
    if (!info) continue;
    const name = info.name.replace(/\[0\]$/, "");
    u[name] = gl.getUniformLocation(program, name);
  }
  return { program, u };
}

interface Target {
  tex: WebGLTexture;
  fbo: WebGLFramebuffer;
  w: number;
  h: number;
  /** Screen pixels per texel: one pixel-art cell, or 1 when smooth. */
  texel: number;
}

export class AtollEngine {
  private gl: WebGL2RenderingContext;
  private bake!: Program;
  private isoBake!: Program;
  /** World tile grid for the isometric view. */
  private tiles: Target | undefined;
  private composite!: Program;
  private sprite!: Program;
  private present!: Program;
  private detail!: Target;
  private current!: Target;
  private previous!: Target;
  private vao!: WebGLVertexArrayObject;

  /** Virtual screen, points. */
  width = 1280;
  height = 800;
  /** Pixels per point. */
  scale = 1;
  private pxW = 1;
  private pxH = 1;

  theme!: ThemeDefinition;
  settings!: ThemeSettings;
  params!: TerrainParams;
  palette!: Palette;
  nightness = 0;
  golden = 0;
  reducedMotion = false;
  visitorsAllowed = true;

  private animator = new TerrainAnimator(120);
  private rects: DesktopRect[] = [];
  private ripples: Ripple[] = [];
  private decorations: Decoration[] = [];
  visitors: Visitor[] = [];
  private visitorFade = 1;
  private visitorRng = mulberry32(1);
  // The desktop read into the scene (shore scenes): landmarks by item kind,
  // bridges and ferries between islands, bottles, moss and swell.
  private features: DesktopFeatures = { landmarks: [], ferries: [] };
  private moss: MossSource[] = [];
  private swell = 0;
  /** Steam over land that has just surfaced. */
  private steams: { x: number; y: number; start: number }[] = [];
  /** Screenshots that arrived while running: their bottles drift in. */
  private bottleArrivals = new Map<string, number>();
  /** The clock file ages are judged by, ms since the epoch. Undefined is now. */
  clockNow?: number;
  cursor: Point | null = null;
  /** Play mode: arrow-key direction for the first visitor. */
  steering: Point | null = null;
  /** Play mode: a point the first visitor heads for while the pointer is held. */
  steerTarget: Point | null = null;

  private needsBake = true;
  private bakedWhileAnimating = false;
  private pendingSettle = false;
  private dirty = true;
  /** The pixel-art step on the canvas. */
  private shownBeat = -1;
  private fadeStart = -1;
  private hasFrame = false;
  private lastTime = 0;
  private raf = 0;
  private active = false;
  private lost = false;
  onSettle?: () => void;
  /** The first presented frame after creation or a resize. */
  onFirstFrame?: () => void;

  constructor(private canvas: HTMLCanvasElement) {
    const gl = canvas.getContext("webgl2", {
      antialias: false,
      alpha: false,
      preserveDrawingBuffer: false,
    });
    if (!gl) throw new Error("WebGL2 unavailable");
    this.gl = gl;
    this.init();
    canvas.addEventListener("webglcontextlost", (e) => {
      e.preventDefault();
      this.lost = true;
      cancelAnimationFrame(this.raf);
    });
    canvas.addEventListener("webglcontextrestored", () => {
      this.lost = false;
      this.init();
      this.allocate();
      this.needsBake = true;
      this.hasFrame = false;
      if (this.active) this.loop();
    });
  }

  private init() {
    const gl = this.gl;
    this.bake = compile(gl, FULLSCREEN_VERT, BAKE_FRAG);
    this.isoBake = compile(gl, FULLSCREEN_VERT, ISO_BAKE_FRAG);
    this.tiles = undefined;
    this.composite = compile(gl, FULLSCREEN_VERT, COMPOSITE_FRAG);
    this.sprite = compile(gl, SPRITE_VERT, SPRITE_FRAG);
    this.present = compile(gl, FULLSCREEN_VERT, PRESENT_FRAG);
    this.vao = gl.createVertexArray();
  }

  private target(w: number, h: number, texel = 1): Target {
    const gl = this.gl;
    const tex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    const fbo = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
    return { tex, fbo, w, h, texel };
  }

  private release(t?: Target) {
    if (!t) return;
    this.gl.deleteTexture(t.tex);
    this.gl.deleteFramebuffer(t.fbo);
  }

  /** A pixel-art cell in whole screen pixels, so every cell is the same size; 0 when smooth. */
  private get cellPx(): number {
    const cell = Math.round((this.params?.pixelCell ?? 0) * this.scale);
    return cell > 1 ? cell : 0;
  }

  /** That cell in points. */
  private get cellPt(): number {
    return this.cellPx / this.scale;
  }

  /** `t` if it fits the screen and pixel size, else a fresh target. Pixel art gets one texel per cell. */
  private fit(t?: Target): Target {
    const texel = this.cellPx || 1;
    const w = Math.ceil(this.pxW / texel);
    const h = Math.ceil(this.pxH / texel);
    if (t && t.w === w && t.h === h && t.texel === texel) return t;
    this.release(t);
    return this.target(w, h, texel);
  }

  private allocate() {
    this.release(this.detail);
    this.release(this.current);
    this.release(this.previous);
    this.detail = this.fit();
    this.current = this.fit();
    this.previous = this.fit();
  }

  /** Sizes the canvas. `ptScale` is CSS pixels per point; the virtual screen follows. */
  resize(cssW: number, cssH: number, ptScale: number, dpr: number) {
    const pxW = Math.max(1, Math.round(cssW * dpr));
    const pxH = Math.max(1, Math.round(cssH * dpr));
    this.width = cssW / ptScale;
    this.height = cssH / ptScale;
    this.scale = ptScale * dpr;
    if (pxW === this.pxW && pxH === this.pxH && this.detail) return;
    this.pxW = pxW;
    this.pxH = pxH;
    this.canvas.width = pxW;
    this.canvas.height = pxH;
    this.allocate();
    this.hasFrame = false;
    this.needsBake = true;
    this.dirty = true;
    this.placeScenery();
    this.validateVisitors();
  }

  // MARK: - Inputs

  setTheme(theme: ThemeDefinition, settings: ThemeSettings, palette: Palette) {
    const changed = this.theme?.id !== theme.id;
    const crossfade = changed && this.hasFrame && !this.reducedMotion;
    this.theme = theme;
    this.palette = palette;
    this.settings = settings;
    this.recompute();
    if (changed) {
      this.respawnVisitors();
      this.placeScenery();
    }
    if (crossfade) {
      [this.current, this.previous] = [this.previous, this.current];
      this.fadeStart = performance.now() / 1000;
    }
    this.needsBake = true;
    this.dirty = true;
  }

  setSettings(settings: ThemeSettings) {
    const visitorsChanged = settings.visitors !== this.settings.visitors;
    const prev = this.settings;
    this.settings = settings;
    const before = this.params;
    this.recompute();
    if (
      before.distance !== this.params.distance ||
      before.windingAmplitude !== this.params.windingAmplitude ||
      prev.iso !== settings.iso ||
      prev.height !== settings.height
    ) {
      this.placeScenery();
      this.validateVisitors();
    }
    if (visitorsChanged) this.syncVisitorSetting();
    this.needsBake = true;
    this.dirty = true;
  }

  setLight(palette: Palette, nightness: number, golden: number) {
    this.palette = palette;
    this.nightness = nightness;
    this.golden = golden;
    this.dirty = true;
  }

  setVisitorsAllowed(allowed: boolean) {
    if (allowed === this.visitorsAllowed) return;
    this.visitorsAllowed = allowed;
    if (allowed) this.respawnVisitors();
    else this.visitors = [];
    this.dirty = true;
  }

  private recompute() {
    this.params = terrainParams(this.theme, this.settings, this.rects.length);
    this.swell = this.showsDesktopDetails ? clutterSwell(this.rects.length) : 0;
  }

  private get showsDesktopDetails() {
    return !!this.theme && this.theme.generator === "shore";
  }

  /** New icon rects. With `animate`, land grows, sinks and slides over 600 ms. */
  setRects(rects: DesktopRect[], animate: boolean) {
    const now = performance.now() / 1000;
    const anim = animate && !this.reducedMotion;
    if (anim) {
      this.addLayoutRipples(this.rects, rects, now);
      this.addArrivals(this.rects, rects, now);
    }
    this.rects = rects;
    this.recompute();
    this.animator.setTarget(
      rects.map((r) => ({ id: r.id, rect: r.rect })),
      now,
      anim,
    );
    this.needsBake = true;
    this.dirty = true;
    this.pendingSettle = true;
    this.validateVisitors();
    this.placeScenery();
  }

  private addLayoutRipples(old: DesktopRect[], next: DesktopRect[], now: number) {
    const oldById = new Map(old.map((r) => [r.id, r.rect]));
    const newById = new Map(next.map((r) => [r.id, r.rect]));
    const center = (r: Rect) => ({ x: r.x + r.w / 2, y: r.y + r.h / 2 });
    const base = (r: Rect) => Math.max(r.w, r.h) / 2 + this.params.distance;
    const ring = (r: Rect, sign: number): Ripple => ({
      ...center(r),
      start: now,
      sign,
      base: base(r),
      speed: 80,
      life: 1.4,
      strength: 1,
    });
    for (const [id, r] of newById) {
      const was = oldById.get(id);
      if (was) {
        const a = center(was);
        const b = center(r);
        if (Math.hypot(a.x - b.x, a.y - b.y) >= this.animator.slideThreshold) {
          this.ripples.push(ring(was, -1), ring(r, 1));
        }
      } else {
        this.ripples.push(ring(r, 1));
      }
    }
    for (const [id, r] of oldById) if (!newById.has(id)) this.ripples.push(ring(r, -1));
    this.ripples = this.ripples.filter((x) => now - x.start < x.life).slice(-MAX_RIPPLES);
  }

  /** New land surfaces with steam; a new screenshot's bottle drifts in from open water. */
  private addArrivals(old: DesktopRect[], next: DesktopRect[], now: number) {
    if (!this.showsDesktopDetails) return;
    const had = new Set(old.map((r) => r.id));
    for (const r of next) {
      if (had.has(r.id)) continue;
      this.steams.push({ x: r.rect.x + r.rect.w / 2, y: r.rect.y, start: now });
      if (isScreenshot(r.name)) this.bottleArrivals.set(r.id, now);
    }
    this.steams = this.steams.filter((s) => now - s.start < STEAM_LIFE).slice(-8);
    for (const [id, t] of this.bottleArrivals) {
      if (now - t >= BOTTLE_DRIFT) this.bottleArrivals.delete(id);
    }
  }

  /** A small ring trailing the cursor, or a splash on click. */
  addRipple(p: Point, splash: boolean) {
    if (this.reducedMotion) return;
    const now = performance.now() / 1000;
    const r: Ripple = splash
      ? { ...p, start: now, sign: 1, base: 4, speed: 110, life: 1.6, strength: 1 }
      : { ...p, start: now, sign: 1, base: 2, speed: 36, life: 0.9, strength: 0.55 };
    this.ripples = [...this.ripples.filter((x) => now - x.start < x.life), r].slice(-MAX_RIPPLES);
    this.dirty = true;
  }

  private settledShapes(): TerrainShape[] {
    return this.animator.settledRects.map((r) => shapeFromRect(r));
  }

  get iso(): boolean {
    return !!this.theme && this.settings.iso;
  }

  /** Tile size, heights, world grid and clamped params for the isometric view. */
  private isoGeometry() {
    const cell = this.cellPt;
    const tile = isoTile(cell);
    const { top, beach, slab, maxH } = isoHeights(this.settings.height, cell, this.theme.generator);
    const params = isoParams(this.params, tile);
    const margin = maxH + 2 * tile;
    const span = this.height + this.width / 2 + 2 * margin;
    const n = Math.ceil(span / tile);
    const origin = [-margin, -this.width / 2 - margin] as const;
    return { tile, top, beach, slab, maxH, cell, params, origin, n };
  }

  /**
   * Coast distance before noise, minus the noise bound. In the isometric view,
   * negative on an island top and otherwise the distance to the nearest cliff.
   */
  private surface(shapes = this.settledShapes()): FieldSampler {
    if (this.iso) {
      const g = this.isoGeometry();
      const gen = this.theme.generator;
      const world = shapes.map((sh) => isoShape(sh, g.top, gen));
      return (p) => isoSurface(p, world, g.params, g.top, gen);
    }
    const params = this.params;
    return (p) => fieldValue(p, shapes, params);
  }

  private fieldSampler(): FieldSampler {
    const f = this.surface();
    const amp = this.params.windingAmplitude;
    return (p) => f(p) - amp;
  }

  /** True over open water or ground, clear of every icon and label. */
  isOpen(p: Point): boolean {
    const f = this.fieldSampler()(p);
    return (
      f > 6 &&
      distanceToRects(
        p,
        this.rects.map((r) => r.rect),
      ) > RULES.iconClearance
    );
  }

  // MARK: - Visitors and scenery

  private get visitorKind() {
    return this.visitorsAllowed && this.settings.visitors ? this.theme.visitor : undefined;
  }

  respawnVisitors() {
    const kind = this.visitorKind;
    if (!kind) {
      this.visitors = [];
      return;
    }
    this.visitors = spawnVisitors(
      kind,
      2,
      { w: this.width, h: this.height },
      this.rects.map((r) => r.rect),
      this.fieldSampler(),
      this.params.seed,
    );
    this.visitorFade = 0;
  }

  private validateVisitors() {
    if (!this.theme) return;
    if (!this.visitorKind) {
      this.visitors = [];
      return;
    }
    const field = this.fieldSampler();
    const rects = this.rects.map((r) => r.rect);
    const ok =
      this.visitors.length > 0 &&
      this.visitors.every(
        (v) =>
          field(v) > RULES.openWater &&
          distanceToRects(v, rects) > RULES.iconClearance &&
          v.x < this.width &&
          v.y < this.height,
      );
    if (!ok) this.respawnVisitors();
  }

  private syncVisitorSetting() {
    if (!this.visitorKind) this.visitors = [];
    else if (this.visitors.length === 0) this.respawnVisitors();
  }

  /** Scatters the theme's decorations over the settled layout. */
  placeScenery() {
    this.planFeatures();
    if (!this.theme || this.theme.decorations.length === 0) {
      this.decorations = [];
      return;
    }
    const shapes = this.settledShapes();
    const params = this.params;
    const count = Math.max(4, Math.min(28, Math.floor((this.width * this.height) / 90_000)));
    let seed = params.seed;
    for (const r of this.animator.settledRects) {
      seed = Math.imul(seed ^ Math.round(r.x + r.w / 2), 0x01000193) ^ Math.round(r.y + r.h / 2);
    }
    this.decorations = placeDecorations(
      this.theme.decorations,
      count,
      { w: this.width, h: this.height },
      this.rects.map((r) => r.rect),
      this.surface(shapes),
      params.windingAmplitude,
      seed >>> 0,
    ).filter(
      (d) =>
        !this.features.landmarks.some(
          (l) =>
            Math.hypot(l.x - d.x, l.y - d.y) < DECORATION_SIZE[d.kind] + LANDMARK_SIZE[l.kind] + 4,
        ),
    );
  }

  /** Lighthouses, volcanoes, stones, bridges, ferries, bottles and moss for the settled layout. */
  private planFeatures() {
    if (!this.showsDesktopDetails || this.rects.length === 0) {
      this.features = { landmarks: [], ferries: [] };
      this.moss = [];
      return;
    }
    const items = this.rects.map((r) => ({
      id: r.id,
      kind: r.kind ?? (r.folder ? "folder" : "doc"),
      name: r.name,
      modified: r.modified,
      bounds: r.rect,
    }));
    const now = this.clockNow ?? Date.now();
    this.features = planDesktopFeatures(
      items,
      { w: this.width, h: this.height },
      this.params.distance,
      this.params.windingAmplitude,
      this.surface(),
      now,
    );
    // In the isometric view the plate sits on raised tiles: moss stays flat-only.
    this.moss = this.iso ? [] : mossSources(items, now, MAX_MOSS);
  }

  private stepVisitors(dt: number) {
    if (this.visitors.length === 0 || dt <= 0) return;
    this.visitorFade = Math.min(1, this.visitorFade + dt / 0.8);
    const field = this.fieldSampler();
    const bounds = { w: this.width, h: this.height };
    const rects = this.rects.map((r) => r.rect);
    this.visitors = this.visitors.map((v, i) => {
      if (i === 0 && (this.steerTarget || this.steering)) {
        return steerVisitor(v, this.steering, dt, bounds, rects, field, this.steerTarget);
      }
      // Reduced motion: only the visitor someone is steering moves.
      if (this.reducedMotion) return v;
      return stepVisitor(v, dt, bounds, rects, field, this.visitorRng, this.cursor);
    });
  }

  // MARK: - Island names

  /** Islands holding exactly one folder get its name in the water beside them. */
  islandLabels(measure: (text: string) => { w: number; h: number }): IslandLabel[] {
    if (!this.theme || this.theme.generator !== "shore" || this.rects.length === 0) return [];
    const bounds = this.rects.map((r) => r.rect);
    const groups = islandGroups(bounds, 2 * this.params.distance);
    const surface = this.surface(bounds.map((r) => shapeFromRect(r)));
    const out: IslandLabel[] = [];
    for (const group of groups) {
      const folders = group.filter((i) => this.rects[i]!.folder);
      if (folders.length !== 1) continue;
      const name = this.rects[folders[0]!]!.name;
      const box = group.map((i) => bounds[i]!).reduce(unionRect);
      const size = measure(name);
      const gap = this.params.distance + 30;
      const candidates = [
        { x: box.x + box.w / 2 - size.w / 2, y: box.y + box.h + gap },
        { x: box.x + box.w + gap, y: box.y + box.h / 2 - size.h / 2 },
        { x: box.x - gap - size.w, y: box.y + box.h / 2 - size.h / 2 },
        { x: box.x + box.w / 2 - size.w / 2, y: box.y - gap - size.h },
      ];
      for (const c of candidates) {
        const inside =
          c.x >= 8 &&
          c.y >= 30 &&
          c.x + size.w <= this.width - 8 &&
          c.y + size.h <= this.height - 8;
        if (!inside) continue;
        const corners = [
          { x: c.x, y: c.y },
          { x: c.x + size.w, y: c.y },
          { x: c.x, y: c.y + size.h },
          { x: c.x + size.w, y: c.y + size.h },
        ];
        if (corners.every((p) => surface(p) - this.params.windingAmplitude > 16)) {
          out.push({ text: name, ...c });
          break;
        }
      }
    }
    return out;
  }

  // MARK: - Loop

  setActive(active: boolean) {
    if (active === this.active) return;
    this.active = active;
    if (active && !this.lost) {
      this.lastTime = performance.now() / 1000;
      this.loop();
    } else {
      cancelAnimationFrame(this.raf);
    }
  }

  private loop = () => {
    this.raf = requestAnimationFrame(this.loop);
    const now = performance.now() / 1000;
    const dt = Math.min(0.1, now - this.lastTime);
    this.lastTime = now;
    if (!this.reducedMotion || this.steering || this.steerTarget) this.stepVisitors(dt);
    this.frame(now);
  };

  private frame(now: number) {
    const animating = this.animator.isAnimating(now);
    this.ripples = this.ripples.filter((r) => now - r.start < r.life);
    const fading = this.fadeStart >= 0 && now - this.fadeStart < CROSSFADE;
    const moving =
      !this.reducedMotion ||
      animating ||
      this.ripples.length > 0 ||
      fading ||
      this.visitors.length > 0 ||
      this.steams.length > 0 ||
      this.bottleArrivals.size > 0;
    if (!moving && !this.dirty && !this.needsBake && !this.bakedWhileAnimating) return;
    // Pixel art moves on an 8 fps beat: the canvas keeps its picture in between.
    const beat = Math.floor(now * 8);
    const everyFrame =
      !this.cellPx ||
      this.dirty ||
      this.needsBake ||
      this.bakedWhileAnimating ||
      animating ||
      fading ||
      this.fadeStart >= 0 ||
      this.ripples.length > 0 ||
      this.steams.length > 0 ||
      !!this.steering ||
      !!this.steerTarget;
    if (!everyFrame && beat === this.shownBeat) return;
    this.shownBeat = beat;
    this.dirty = false;
    const gl = this.gl;
    const detail = this.detail;
    this.detail = this.fit(detail);
    if (this.detail !== detail) this.needsBake = true;
    this.current = this.fit(this.current);
    gl.bindVertexArray(this.vao);
    gl.viewport(0, 0, this.current.w, this.current.h);
    gl.disable(gl.BLEND);

    if (this.needsBake || animating || this.bakedWhileAnimating) {
      this.encodeBake(now);
      this.bakedWhileAnimating = animating;
      this.needsBake = false;
      if (!animating) this.animator.prune(now);
    }
    if (!animating && this.pendingSettle) {
      this.pendingSettle = false;
      this.onSettle?.();
    }

    gl.bindFramebuffer(gl.FRAMEBUFFER, this.current.fbo);
    this.encodeComposite(now);
    this.encodeSprites(now);

    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.viewport(0, 0, this.pxW, this.pxH);
    gl.disable(gl.BLEND);
    const p = this.present;
    gl.useProgram(p.program);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, this.current.tex);
    gl.uniform1i(p.u.uCurrent!, 0);
    gl.activeTexture(gl.TEXTURE1);
    gl.bindTexture(gl.TEXTURE_2D, this.previous.tex);
    gl.uniform1i(p.u.uPrevious!, 1);
    const fade = this.fadeStart < 0 ? 1 : Math.min(1, (now - this.fadeStart) / CROSSFADE);
    if (fade >= 1) this.fadeStart = -1;
    gl.uniform1f(p.u.uFade!, fade);
    gl.uniform1f(p.u.uCellPx!, this.current.texel);
    gl.uniform1f(p.u.uPreviousPx!, this.previous.texel);
    gl.uniform2f(p.u.uSize!, this.pxW, this.pxH);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    if (!this.hasFrame) this.onFirstFrame?.();
    this.hasFrame = true;
  }

  private seedOffset(): [number, number] {
    return [(this.params.seed & 0xffff) * 0.37, (this.params.seed >>> 16) * 0.53];
  }

  private encodeIsoBake(now: number) {
    const gl = this.gl;
    const g = this.isoGeometry();
    if (!this.tiles || this.tiles.w !== g.n || this.tiles.h !== g.n) {
      this.release(this.tiles);
      this.tiles = this.target(g.n, g.n);
    }
    const shapes = this.animator.shapes(now).slice(0, MAX_SHAPES);
    const packed = new Float32Array(MAX_SHAPES * 4);
    const ts = new Float32Array(MAX_SHAPES);
    shapes.forEach((sh, i) => {
      const w = isoShape(sh, g.top, this.theme.generator);
      packed.set([w.cx, w.cy, w.hw, w.hh], i * 4);
      ts[i] = sh.t;
    });
    const b = this.isoBake;
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.tiles.fbo);
    gl.viewport(0, 0, g.n, g.n);
    gl.useProgram(b.program);
    gl.uniform1i(b.u.uCount!, shapes.length);
    gl.uniform4fv(b.u.uShapes!, packed);
    gl.uniform4fv(b.u.uT!, ts);
    gl.uniform1f(b.u.uTile!, g.tile);
    gl.uniform2f(b.u.uOrigin!, ...g.origin);
    gl.uniform1f(b.u.uDistance!, g.params.distance);
    gl.uniform1f(b.u.uAmp!, g.params.windingAmplitude);
    gl.uniform1f(b.u.uK!, g.params.smoothingK);
    gl.uniform1f(b.u.uCorner!, g.params.cornerRadius);
    gl.uniform2f(b.u.uSeedOffset!, ...this.seedOffset());
    gl.uniform1i(b.u.uGenerator!, GENERATOR_INDEX[this.theme.generator]);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    gl.viewport(0, 0, this.current.w, this.current.h);
  }

  private encodeBake(now: number) {
    if (this.iso) {
      this.encodeIsoBake(now);
      return;
    }
    const gl = this.gl;
    const shapes = this.animator.shapes(now).slice(0, MAX_SHAPES);
    const s = this.scale;
    const packed = new Float32Array(MAX_SHAPES * 4);
    const ts = new Float32Array(MAX_SHAPES);
    shapes.forEach((sh, i) => {
      packed.set([sh.cx * s, sh.cy * s, sh.hw * s, sh.hh * s], i * 4);
      ts[i] = sh.t;
    });
    const b = this.bake;
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.detail.fbo);
    gl.useProgram(b.program);
    gl.uniform2f(b.u.uGrid!, this.detail.w, this.detail.h);
    gl.uniform1f(b.u.uTexel!, this.detail.texel);
    gl.uniform1i(b.u.uCount!, shapes.length);
    gl.uniform4fv(b.u.uShapes!, packed);
    gl.uniform4fv(b.u.uT!, ts);
    gl.uniform1f(b.u.uScale!, s);
    gl.uniform1f(b.u.uDistance!, this.params.distance);
    gl.uniform1f(b.u.uAmp!, this.params.windingAmplitude);
    gl.uniform1f(b.u.uK!, this.params.smoothingK);
    gl.uniform1f(b.u.uCorner!, this.params.cornerRadius);
    gl.uniform2f(b.u.uSeedOffset!, ...this.seedOffset());
    gl.uniform1i(b.u.uGenerator!, GENERATOR_INDEX[this.theme.generator]);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }

  private encodeComposite(now: number) {
    const gl = this.gl;
    const c = this.composite;
    const u = c.u;
    gl.useProgram(c.program);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, this.detail.tex);
    gl.uniform1i(u.uDetail!, 0);
    const pal = this.palette;
    gl.uniform3f(u.uPlate!, pal.plate.r, pal.plate.g, pal.plate.b);
    gl.uniform3f(u.uEdge!, pal.edge.r, pal.edge.g, pal.edge.b);
    gl.uniform3f(u.uLine!, pal.line.r, pal.line.g, pal.line.b);
    gl.uniform3f(u.uNear!, pal.near.r, pal.near.g, pal.near.b);
    gl.uniform3f(u.uFar!, pal.far.r, pal.far.g, pal.far.b);
    gl.uniform3f(u.uAccent!, pal.accent.r, pal.accent.g, pal.accent.b);
    gl.uniform3f(u.uShadow!, pal.shadow.r, pal.shadow.g, pal.shadow.b);
    gl.uniform1f(u.uTime!, now % 3600);
    gl.uniform1f(u.uScale!, this.scale);
    gl.uniform1f(u.uBrightness!, this.settings.brightness / 100);
    gl.uniform1i(u.uGenerator!, GENERATOR_INDEX[this.theme.generator]);
    gl.uniform1i(u.uStyle!, STYLE_INDEX[this.theme.style]);
    gl.uniform1f(u.uBandPlate!, this.params.bands.plate);
    gl.uniform1f(u.uBandLine!, this.params.bands.line);
    gl.uniform1f(u.uBandNear!, this.params.bands.near);
    gl.uniform1f(u.uShallowsExtra!, this.params.shallowsExtra);
    gl.uniform1f(u.uCloudCover!, this.settings.cloudCover / 100);
    gl.uniform2f(u.uSeedOffset!, ...this.seedOffset());
    gl.uniform2f(u.uSize!, this.pxW, this.pxH);
    gl.uniform1i(u.uAnimate!, this.reducedMotion ? 0 : 1);
    gl.uniform1f(u.uPixelCell!, this.cellPt);
    gl.uniform1f(u.uTexel!, this.current.texel);
    const ra = new Float32Array(MAX_RIPPLES * 4);
    const rb = new Float32Array(MAX_RIPPLES * 4);
    this.ripples.forEach((r, i) => {
      ra.set([r.x * this.scale, r.y * this.scale, Math.max(0, now - r.start), r.sign], i * 4);
      rb.set([r.base, r.speed, r.life, r.strength], i * 4);
    });
    gl.uniform1i(u.uRippleCount!, this.ripples.length);
    gl.uniform4fv(u.uRippleA!, ra);
    gl.uniform4fv(u.uRippleB!, rb);
    gl.uniform1f(u.uNightness!, this.nightness);
    gl.uniform1f(u.uGolden!, this.golden);
    const cur = this.cursor;
    gl.uniform2f(u.uCursor!, cur ? cur.x * this.scale : -9999, cur ? cur.y * this.scale : -9999);
    gl.uniform1f(u.uCursorActive!, cur ? 1 : 0);
    gl.uniform1f(u.uSwell!, this.swell);
    const moss = new Float32Array(MAX_MOSS * 4);
    const amounts = new Float32Array(MAX_MOSS);
    this.moss.forEach((m, i) => {
      moss.set([m.cx * this.scale, m.cy * this.scale, m.hw * this.scale, m.hh * this.scale], i * 4);
      amounts[i] = m.amount;
    });
    gl.uniform1i(u.uMossCount!, this.moss.length);
    gl.uniform4fv(u.uMoss!, moss);
    gl.uniform4fv(u.uMossAmount!, amounts);
    gl.uniform1f(u.uMossReach!, this.params.distance * this.scale);
    gl.uniform1i(u.uIso!, this.iso ? 1 : 0);
    gl.uniform1i(u.uTiles!, 1);
    if (this.iso && this.tiles) {
      const g = this.isoGeometry();
      gl.activeTexture(gl.TEXTURE1);
      gl.bindTexture(gl.TEXTURE_2D, this.tiles.tex);
      gl.activeTexture(gl.TEXTURE0);
      gl.uniform2f(u.uTileN!, this.tiles.w, this.tiles.h);
      gl.uniform1f(u.uTile!, g.tile);
      gl.uniform2f(u.uOrigin!, ...g.origin);
      gl.uniform1f(u.uTop!, g.top);
      gl.uniform1f(u.uBeach!, g.beach);
      gl.uniform1f(u.uSlab!, g.slab);
      gl.uniform1f(u.uMaxH!, g.maxH);
    }
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }

  /**
   * How far up the screen a sprite stands: on the trees or dunes around a
   * clearing, and above the treetops for things carried by the wind.
   */
  private spriteLift(): (x: number, y: number, kind: VisitorKind | DecorationKind) => number {
    if (!this.iso || this.theme.generator !== "clearing") return () => 0;
    const g = this.isoGeometry();
    const world = this.settledShapes().map((sh) => isoShape(sh, g.top, "clearing"));
    const dunes = this.theme.style === "dunes";
    return (x, y, kind) => {
      if (kind === "leaves" || kind === "petals") return g.top;
      const p = { x, y };
      return clearingHeight(p, isoGround(p, world, g.params), g, dunes);
    };
  }

  private encodeSprites(now: number) {
    this.steams = this.steams.filter((st) => now - st.start < STEAM_LIFE);
    const { landmarks, ferries } = this.features;
    if (
      this.visitors.length === 0 &&
      this.decorations.length === 0 &&
      landmarks.length === 0 &&
      ferries.length === 0 &&
      this.steams.length === 0
    )
      return;
    const gl = this.gl;
    const p = this.sprite;
    const u = p.u;
    const cell = this.cellPx;
    const pixel = cell > 0;
    const { w, h, texel } = this.current;
    const snap = (x: number) => (pixel ? Math.round(x / cell) * cell : x);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    gl.useProgram(p.program);
    // Whole cells can reach a little past the edge of the screen.
    gl.uniform2f(u.uViewport!, w * texel, h * texel);
    gl.uniform1f(u.uCellPx!, cell);
    gl.uniform1f(u.uNightness!, this.nightness);
    gl.uniform1f(u.uSpriteScale!, this.scale);
    // The lighthouse beam lights water only, never a label's plate.
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, this.detail.tex);
    gl.uniform1i(u.uDetail!, 0);
    const iso = this.iso;
    gl.uniform1i(u.uIso!, iso ? 1 : 0);
    const lift = this.spriteLift();
    /** A sprite, or in the isometric view a model `z` points tall lifted onto what it stands on. */
    const draw = (
      x: number,
      y: number,
      heading: number,
      phase: number,
      half: number,
      index: number,
      z: number,
      alpha: number,
      scale = 1,
      liftKind?: VisitorKind | DecorationKind,
    ) => {
      // Models need more pixel-art cells than flat sprites to read as 3D.
      const modelScale = (pixel ? 1.9 : 1.3) * scale;
      const up = z > 0 && liftKind ? lift(x, y, liftKind) : 0;
      gl.uniform2f(u.uCenter!, snap(x * this.scale), snap((y - up) * this.scale));
      // Flat sprites (bridges, steam) keep their screen heading; models turn in the world.
      gl.uniform1f(u.uHeading!, z > 0 ? worldHeading(heading) : heading);
      gl.uniform1f(u.uPhase!, phase);
      gl.uniform1f(u.uHalf!, (z > 0 ? (half + z) * modelScale : half) * this.scale);
      gl.uniform1f(u.uModelScale!, modelScale);
      gl.uniform1i(u.uKind!, index);
      gl.uniform1f(u.uZTop!, z);
      gl.uniform1f(u.uAlpha!, alpha);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    };
    const modelHeight = (kind: VisitorKind | DecorationKind) =>
      iso ? (ISO_MODEL_HEIGHT[kind] ?? 0) : 0;
    const t = this.reducedMotion ? 0 : now;
    // Pixel art steps everything on the same beat, so the frames in between can be skipped.
    const sway = pixel ? Math.floor(t * 4) / 4 : t;
    const step = pixel ? Math.floor(t * 8) / 8 : t;
    const sprites: { y: number; paint: () => void }[] = [];
    // Scenery first, so visitors pass over it; in the isometric view, back to front.
    for (const d of this.decorations) {
      const sways = d.kind === "palm" || d.kind === "reed";
      const phase = sways ? sway + d.phase : d.phase;
      const half = DECORATION_SIZE[d.kind] * d.scale * 1.5 * (pixel ? 1.4 : 1);
      const rotation = ROTATES[d.kind] ? d.rotation : 0;
      sprites.push({
        y: d.y,
        paint: () =>
          draw(
            d.x,
            d.y,
            rotation,
            phase,
            half,
            SPRITE_INDEX[d.kind],
            modelHeight(d.kind),
            1,
            d.scale,
            d.kind,
          ),
      });
    }
    // Landmarks: scenery that belongs to an item, then the boats and steam that move.
    const beam = !iso && this.nightness > 0.15;
    for (const l of landmarks) {
      let { x, y } = l;
      const arrived =
        l.kind === "bottle" && l.itemId ? this.bottleArrivals.get(l.itemId) : undefined;
      if (arrived !== undefined) {
        const k = (1 - Math.min(1, (now - arrived) / BOTTLE_DRIFT)) ** 3;
        x += Math.cos(l.heading) * 140 * k;
        y += Math.sin(l.heading) * 140 * k;
      }
      const sways = l.kind === "lighthouse" || l.kind === "volcano" || l.kind === "bottle";
      const phase = sways ? sway + l.phase : l.phase;
      // Bridges and stones keep the line they were laid on; the rest stand upright.
      const heading = l.kind === "bridge" || l.kind === "stone" ? l.heading : 0;
      // The side-view lighthouse and volcano stand taller than their footprint;
      // at night the lighthouse's quad grows to hold the beam's sweep.
      const reach =
        l.kind === "lighthouse" ? 28 : l.kind === "volcano" ? 34 : LANDMARK_SIZE[l.kind] * 1.5;
      const half = l.kind === "lighthouse" && beam ? 96 : reach * (pixel ? 1.4 : 1);
      const z = iso ? LANDMARK_ISO_HEIGHT[l.kind] : 0;
      sprites.push({
        y,
        paint: () => draw(x, y, heading, phase, half, LANDMARK_SPRITE[l.kind], z, 1),
      });
    }
    for (const route of ferries) {
      const f = ferryPosition(route, step);
      const heading = pixel ? Math.round(f.heading / (Math.PI / 4)) * (Math.PI / 4) : f.heading;
      const half = LANDMARK_SIZE.ferry * (pixel ? 1.4 : 1);
      const z = iso ? LANDMARK_ISO_HEIGHT.ferry : 0;
      sprites.push({
        y: f.y,
        paint: () => draw(f.x, f.y, heading, step, half, LANDMARK_SPRITE.ferry, z, 1),
      });
    }
    for (const st of this.steams) {
      const age = now - st.start;
      const phase = pixel ? Math.floor(age * 8) / 8 : age;
      const half = LANDMARK_SIZE.steam * (pixel ? 1.4 : 1);
      sprites.push({
        y: Number.POSITIVE_INFINITY,
        paint: () =>
          draw(st.x, st.y, 0, phase, half, LANDMARK_SPRITE.steam, 0, 1 - age / STEAM_LIFE),
      });
    }
    for (const v of this.visitors) {
      const heading = pixel ? Math.round(v.heading / (Math.PI / 4)) * (Math.PI / 4) : v.heading;
      const phase = pixel ? Math.floor(v.phase * 8) / 8 : v.phase;
      const half = VISITOR_SPRITE[v.kind] * (pixel ? 1.4 : 1);
      const alpha = pixel ? (this.visitorFade >= 0.5 ? 1 : 0) : this.visitorFade;
      sprites.push({
        y: iso ? v.y : Number.POSITIVE_INFINITY,
        paint: () =>
          draw(
            v.x,
            v.y,
            heading,
            phase,
            half,
            SPRITE_INDEX[v.kind],
            modelHeight(v.kind),
            alpha,
            1,
            v.kind,
          ),
      });
    }
    // Back to front in the isometric view; flat, landmarks keep scenery's order under visitors.
    if (iso) sprites.sort((a, b) => a.y - b.y);
    for (const s of sprites) s.paint();
    gl.disable(gl.BLEND);
  }

  destroy() {
    this.setActive(false);
    const ext = this.gl.getExtension("WEBGL_lose_context");
    ext?.loseContext();
  }
}
