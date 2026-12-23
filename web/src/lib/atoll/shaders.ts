// GLSL ES 3.00 port of Atoll/Render/Shaders/Terrain.msl. Pixel coordinates are
// y-down like Metal's; each fragment shader flips gl_FragCoord by its target's
// height. Pixel art bakes and draws one texel per cell; PRESENT_FRAG blows it up.
// The coast field is stored packed in RGBA8 (24-bit fixed point), so the bake
// needs no float render-target extension.

export const MAX_SHAPES = 96;
export const MAX_RIPPLES = 16;
/** Old items whose islands grow moss. */
export const MAX_MOSS = 48;

const COMMON = /* glsl */ `#version 300 es
precision highp float;
precision highp int;

vec3 mod289(vec3 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
vec2 mod289(vec2 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
vec3 permute(vec3 x) { return mod289(((x * 34.0) + 1.0) * x); }

float snoise(vec2 v) {
  const vec4 C = vec4(0.211324865405187, 0.366025403784439, -0.577350269189626, 0.024390243902439);
  vec2 i = floor(v + dot(v, C.yy));
  vec2 x0 = v - i + dot(i, C.xx);
  vec2 i1 = (x0.x > x0.y) ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
  vec4 x12 = x0.xyxy + C.xxzz;
  x12.xy -= i1;
  i = mod289(i);
  vec3 p = permute(permute(i.y + vec3(0.0, i1.y, 1.0)) + i.x + vec3(0.0, i1.x, 1.0));
  vec3 m = max(0.5 - vec3(dot(x0, x0), dot(x12.xy, x12.xy), dot(x12.zw, x12.zw)), 0.0);
  m = m * m;
  m = m * m;
  vec3 x = 2.0 * fract(p * C.www) - 1.0;
  vec3 h = abs(x) - 0.5;
  vec3 ox = floor(x + 0.5);
  vec3 a0 = x - ox;
  m *= 1.79284291400159 - 0.85373472095314 * (a0 * a0 + h * h);
  vec3 g;
  g.x = a0.x * x0.x + h.x * x0.y;
  g.yz = a0.yz * x12.xz + h.yz * x12.yw;
  return 130.0 * dot(m, g);
}

float fbm(vec2 p) {
  return 0.55 * snoise(p) + 0.3 * snoise(p * 2.03 + 17.1) + 0.15 * snoise(p * 4.01 - 9.7);
}

float hash21(vec2 p) {
  ivec2 i = ivec2(floor(p));
  uint h = uint(i.x) * 1597334677u ^ uint(i.y) * 3812015801u;
  h = (h ^ (h >> 16)) * 2246822519u;
  h = (h ^ (h >> 13)) * 3266489917u;
  h ^= h >> 16;
  return float(h) * (1.0 / 4294967296.0);
}

float smin(float a, float b, float k) {
  float h = max(k - abs(a - b), 0.0) / k;
  return min(a, b) - h * h * k * 0.25;
}

float bayer4(vec2 cell) {
  int x = int(mod(mod(cell.x, 4.0) + 4.0, 4.0));
  int y = int(mod(mod(cell.y, 4.0) + 4.0, 4.0));
  int m[16] = int[16](0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5);
  return (float(m[y * 4 + x]) + 0.5) / 16.0;
}
`;

export const FULLSCREEN_VERT = /* glsl */ `#version 300 es
void main() {
  vec2 pos = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
  gl_Position = vec4(pos * 2.0 - 1.0, 0.0, 1.0);
}
`;

/** Coast field: smooth union of one rounded rect per icon, plus the coast noise. */
export const BAKE_FRAG = /* glsl */ `${COMMON}
uniform vec2 uGrid;    // detail size, texels
uniform float uTexel;  // pixels per texel: one pixel-art cell, or 1
uniform int uCount;
uniform vec4 uShapes[${MAX_SHAPES}]; // center.xy, halfSize.xy (pixels)
uniform vec4 uT[${MAX_SHAPES / 4}]; // growth, four per vec4
uniform float uScale;
uniform float uDistance;
uniform float uAmp;
uniform float uK;
uniform float uCorner;
uniform vec2 uSeedOffset;
uniform int uGenerator;
out vec4 outColor;

void main() {
  vec2 p = vec2(gl_FragCoord.x, uGrid.y - gl_FragCoord.y) * uTexel;
  float d = 4000.0;
  for (int i = 0; i < uCount; i++) {
    vec4 s = uShapes[i];
    float t = uT[i / 4][i % 4];
    vec2 h = s.zw * t;
    float r = min(uCorner * uScale * t, min(h.x, h.y));
    vec2 q = abs(p - s.xy) - h + r;
    float box = (length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r) / uScale;
    float di = box - uDistance * t + (1.0 - t) * (uAmp + 8.0);
    d = smin(d, di, uK);
  }
  vec2 pt = p / uScale + uSeedOffset;
  float n;
  if (uGenerator == 1) {
    n = 0.7 * snoise(pt / 52.0) + 0.3 * snoise(pt / 26.0);
  } else if (uGenerator == 2) {
    n = 0.5 * snoise(pt / 90.0) + 0.5 * snoise(pt / 22.0);
  } else {
    n = 0.65 * snoise(pt / 170.0) + 0.35 * snoise(pt / 62.0);
  }
  float s = clamp(d + clamp(n, -1.0, 1.0) * uAmp, -2047.0, 2047.0);
  float x = floor((s + 2048.0) / 4096.0 * 16777215.0 + 0.5);
  float r8 = floor(x / 65536.0);
  float g8 = floor((x - r8 * 65536.0) / 256.0);
  float b8 = x - r8 * 65536.0 - g8 * 256.0;
  outColor = vec4(r8, g8, b8, 255.0) / 255.0;
}
`;

/**
 * Isometric coast field: one texel per world tile, holding the coast distance
 * at the tile's center. Shapes arrive in world points.
 */
export const ISO_BAKE_FRAG = /* glsl */ `${COMMON}
uniform int uCount;
uniform vec4 uShapes[${MAX_SHAPES}]; // world center.xy, half.xy (points)
uniform vec4 uT[${MAX_SHAPES / 4}];
uniform float uTile;
uniform vec2 uOrigin;
uniform float uDistance;
uniform float uAmp;
uniform float uK;
uniform float uCorner;
uniform vec2 uSeedOffset;
uniform int uGenerator;
out vec4 outColor;

void main() {
  vec2 p = uOrigin + (floor(gl_FragCoord.xy) + 0.5) * uTile;
  float d = 4000.0;
  for (int i = 0; i < uCount; i++) {
    vec4 s = uShapes[i];
    float t = uT[i / 4][i % 4];
    vec2 h = s.zw * t;
    float r = min(uCorner * t, min(h.x, h.y));
    vec2 q = abs(p - s.xy) - h + r;
    float box = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
    d = smin(d, box - uDistance * t + (1.0 - t) * (uAmp + 8.0), uK);
  }
  vec2 pt = p + uSeedOffset;
  float n;
  if (uGenerator == 1) n = 0.7 * snoise(pt / 52.0) + 0.3 * snoise(pt / 26.0);
  else if (uGenerator == 2) n = 0.5 * snoise(pt / 90.0) + 0.5 * snoise(pt / 22.0);
  else n = 0.65 * snoise(pt / 170.0) + 0.35 * snoise(pt / 62.0);
  float sd = clamp(d + clamp(n, -1.0, 1.0) * uAmp, -2047.0, 2047.0);
  float x = floor((sd + 2048.0) / 4096.0 * 16777215.0 + 0.5);
  float r8 = floor(x / 65536.0);
  float g8 = floor((x - r8 * 65536.0) / 256.0);
  float b8 = x - r8 * 65536.0 - g8 * 256.0;
  outColor = vec4(r8, g8, b8, 255.0) / 255.0;
}
`;

export const COMPOSITE_FRAG = /* glsl */ `${COMMON}
uniform sampler2D uDetail;
uniform vec3 uPlate, uEdge, uLine, uNear, uFar, uAccent, uShadow;
uniform float uTime;
uniform float uScale;
uniform float uBrightness;
uniform int uGenerator;
uniform int uStyle;
uniform float uBandPlate, uBandLine, uBandNear;
uniform float uShallowsExtra;
uniform float uCloudCover;
uniform vec2 uSeedOffset;
uniform vec2 uSize;        // screen, pixels
uniform float uTexel;      // pixels per texel: one pixel-art cell, or 1
uniform int uAnimate;
uniform float uPixelCell;
uniform int uRippleCount;
uniform vec4 uRippleA[${MAX_RIPPLES}]; // center.xy, age, sign
uniform vec4 uRippleB[${MAX_RIPPLES}]; // base, speed, life, strength
uniform float uNightness;
uniform float uGolden;
uniform vec2 uCursor;
uniform float uCursorActive;
uniform int uIso;
uniform sampler2D uTiles;  // world tile grid: coast distance at each tile's center
uniform vec2 uTileN;       // grid size, tiles
uniform float uTile;       // tile edge, world points
uniform vec2 uOrigin;      // world position of tile (0, 0)
uniform float uTop;        // island top height, points
uniform float uBeach;      // beach step height, points
uniform float uSlab;       // cloud thickness, points
uniform float uMaxH;       // highest point in the scene, points
uniform float uSwell;      // 0 calm ... 1 whitecaps: how crowded the desktop is
uniform int uMossCount;
uniform vec4 uMoss[${MAX_MOSS}];          // center.xy, halfSize.xy (pixels)
uniform vec4 uMossAmount[${MAX_MOSS / 4}]; // 0...1, four per vec4
uniform float uMossReach;  // coast distance, pixels
out vec4 outColor;

struct Shade {
  float s;
  vec2 pt;
  float t;
  float dither; // where a tone step falls, 0...1; 0.5 when smooth
  bool pixel;
  vec2 cell;    // pixel-art cell on screen
  float slope;  // pixel mode: which way the coast faces, +1 up-left (lit) ... -1 down-right
};

float qz(float k, float levels, Shade sh) {
  k = clamp(k, 0.0, 1.0);
  if (!sh.pixel) return k;
  return clamp(floor(k * levels + sh.dither) / levels, 0.0, 1.0);
}

float edgeMask(float x, float edge, float soft, Shade sh) {
  return sh.pixel ? step(x, edge) : 1.0 - smoothstep(edge - soft, edge, x);
}

float sampleS(vec2 px) {
  ivec2 sz = textureSize(uDetail, 0);
  ivec2 c = ivec2(clamp(vec2(px.x / uTexel, float(sz.y) - px.y / uTexel), vec2(0.0), vec2(sz - 1)));
  vec4 v = texelFetch(uDetail, c, 0);
  vec3 b = floor(v.rgb * 255.0 + 0.5);
  float x = b.r * 65536.0 + b.g * 256.0 + b.b;
  return x / 16777215.0 * 4096.0 - 2048.0;
}

/**
 * Light from the upper left on the rim of raised land: lit side towards
 * light, far side towards dark. Smooth drawing stays as it is.
 */
vec3 rimLight(vec3 c, vec3 light, vec3 dark, Shade sh) {
  if (!sh.pixel) return c;
  float k = sh.slope + (sh.dither - 0.5) * 0.5;
  if (k > 0.35) return mix(c, light, 0.35);
  if (k < -0.35) return mix(c, dark, 0.28);
  return c;
}

vec3 fireflies(vec3 c, Shade sh, vec2 px) {
  if (uNightness < 0.05 || sh.s < 30.0) return c;
  float cellSize = 46.0;
  vec2 cell = floor(sh.pt / cellSize);
  float h = hash21(cell + vec2(77.0, 13.0));
  if (h < 0.55) return c;
  vec2 home = (cell + 0.5) * cellSize;
  vec2 pos = home + vec2(sin(sh.t * (0.6 + h) + h * 30.0), cos(sh.t * (0.5 + h * 0.7) + h * 11.0)) * cellSize * 0.32;
  float d = length(sh.pt - pos);
  float blink = 0.5 + 0.5 * sin(sh.t * (1.5 + h * 2.0) + h * 50.0);
  float near = uCursorActive * (1.0 - smoothstep(30.0, 160.0, length(px - uCursor) / uScale));
  float radius = 1.6 + 1.4 * near;
  float glow = sh.pixel ? step(d, radius + 1.0) : 1.0 - smoothstep(radius * 0.4, radius * 2.6, d);
  vec3 fly = vec3(0.92, 0.96, 0.55);
  return mix(c, fly, glow * blink * (0.55 + 0.45 * near) * uNightness * smoothstep(30.0, 60.0, sh.s));
}

vec3 shadeShore(Shade sh) {
  float s = sh.s, t = sh.t;
  vec2 pt = sh.pt;
  float near = uBandNear + uShallowsExtra;
  if (s <= uBandPlate) {
    vec3 c = uPlate;
    if (!sh.pixel) c *= 0.985 + 0.015 * snoise(pt / 60.0);
    if (uStyle == 1) {
      float hatch = step(0.9, fract((pt.x - pt.y) / 9.0)) * smoothstep(-40.0, -14.0, s);
      c = mix(c, uLine, hatch * 0.22);
    }
    return c;
  }
  if (s <= 0.0) {
    float wet = qz(smoothstep(uBandPlate, 0.0, s), 2.0, sh);
    vec3 c = mix(uPlate, uEdge, wet);
    return wet > 0.75 ? rimLight(c, uLine, uPlate * 0.7, sh) : c;
  }
  float k = smoothstep(uBandLine, near, s);
  vec3 c = mix(uNear, uFar, qz(k, 4.0, sh));

  if (uStyle == 1 && sh.pixel) {
    // Pen strokes one cell wide, closer together in each deeper band.
    float band = floor(k * 2.99);
    float period = 9.0 - 2.0 * band;
    float along = sh.cell.x + sh.cell.y;
    float stroke = step(along - floor(along / period) * period, 0.5) * step(-0.4, snoise(vec2(floor(along / period) * 5.3, (sh.cell.x - sh.cell.y) / 26.0)));
    c = mix(c, uShadow, stroke * (0.16 + 0.08 * band));
    return mix(c, uLine, step(s, max(2.0, uPixelCell)));
  }
  if (uStyle == 1) {
    float spacing = mix(14.0, 7.0, k);
    float l = 1.0 - smoothstep(0.0, 0.9, abs(fract((pt.x + pt.y * 0.6) / spacing) - 0.5) * spacing);
    c = mix(c, uShadow, l * (0.18 + 0.25 * k));
    c = mix(c, uLine, edgeMask(s, 2.0, 1.2, sh));
    return c;
  }

  // A crowded desktop raises a swell: longer reach, faster, brighter crests.
  float reach = near + 20.0 + 60.0 * uSwell;
  if (s < reach) {
    float phase = (s + t * (7.0 + 6.0 * uSwell) + 4.0 * snoise(pt / 90.0)) / (16.0 + 8.0 * uSwell);
    float crest = fract(phase);
    float spacing = 16.0 + 8.0 * uSwell;
    // Pixel crests are exactly one cell thick, in dashes that slide along the shore.
    float width = sh.pixel ? max(uPixelCell / spacing, 0.08) : 0.08 + 0.04 * uSwell;
    float dash = sh.pixel ? step(-0.1 - 0.4 * uSwell, snoise(vec2(pt.x + pt.y, pt.x - pt.y) / 30.0 + vec2(t * 0.12, floor(phase) * 3.7))) : 1.0;
    float wave = dash * step(crest, width) * (1.0 - smoothstep(mix(near * 0.5, near, uSwell), reach, s)) * step(uBandLine + 3.0, s);
    c = mix(c, uLine, wave * (0.35 + 0.25 * uSwell));
  }

  // Whitecaps out in open water, only when the swell is up.
  if (uSwell > 0.01 && s > near + 10.0) {
    vec2 drift = pt + vec2(t * 9.0, t * 4.0);
    float n = snoise(drift / 34.0) * 0.6 + snoise(drift / 13.0) * 0.4;
    float cap = edgeMask(-n, -(1.0 - 0.38 * uSwell), 0.06, sh);
    c = mix(c, uLine, cap * 0.75 * smoothstep(near + 10.0, near + 40.0, s));
  }

  if (s > uBandLine + 4.0) {
    vec2 uv = sh.pt - uSeedOffset;
    float width = uSize.x / uScale;
    float moonX = width * 0.72, sunX = width * 0.28;
    float spread = 10.0 + uv.y * 0.05;
    float dash = step(0.45, snoise(vec2(uv.x / 7.0, uv.y / 2.2 + t * 1.2)));
    float moon = (1.0 - smoothstep(spread * 0.4, spread, abs(uv.x - moonX))) * dash;
    float sun = (1.0 - smoothstep(spread * 0.5, spread * 1.3, abs(uv.x - sunX))) * dash;
    c = mix(c, uAccent, moon * uNightness * 0.5);
    c = mix(c, uAccent, sun * uGolden * 0.55);
  }

  if (s > near) {
    vec2 cell = sh.pixel ? floor(sh.cell / 6.0) : floor(pt / 18.0);
    float h = hash21(cell + floor(uSeedOffset));
    float blink = step(0.55, fract(t * (0.25 + h * 0.4) + h * 7.0));
    float spark;
    if (sh.pixel) {
      // One cell, opening into a small cross at the top of its twinkle.
      vec2 o = abs(sh.cell - cell * 6.0 - 1.0 - floor(vec2(fract(h * 71.0), fract(h * 13.0)) * 4.0));
      float peak = step(0.85, fract(t * (0.25 + h * 0.4) + h * 7.0));
      spark = step(mix(0.93, 0.82, uNightness), h) * blink * (o.x + o.y < 0.5 ? 1.0 : (o.x + o.y < 1.5 ? 0.55 * peak : 0.0));
    } else {
      vec2 f = fract(pt / 18.0) - 0.5;
      spark = step(mix(0.9, 0.8, uNightness), h) * smoothstep(0.1, 0.0, length(f)) * blink;
    }
    c = mix(c, uAccent, spark * 0.85 * smoothstep(near, near + 30.0, s));
  }

  float breathe = 0.7 + 0.3 * sin(t * 1.1 + snoise(pt / 80.0) * 2.5);
  float foamEdge = uBandLine * breathe;
  c = mix(c, uLine, edgeMask(s, foamEdge, 1.5, sh));
  return c;
}

/** Moss in patches on the wet sand of old items' islands. The plate stays clean. */
vec3 mossOver(vec3 c, Shade sh, vec2 spx) {
  if (sh.s <= uBandPlate || sh.s > 1.0) return c;
  float w = 0.0;
  for (int i = 0; i < uMossCount; i++) {
    vec4 m = uMoss[i];
    vec2 q = abs(spx - m.xy) - m.zw;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
    w = max(w, uMossAmount[i / 4][i % 4] * (1.0 - smoothstep(uMossReach * 1.05, uMossReach * 1.5, d)));
  }
  if (w <= 0.0) return c;
  float clump = fbm(sh.pt / 16.0) * 0.5 + 0.5;
  float grown = edgeMask(clump, w * 0.85, 0.06, sh);
  vec3 green = mix(vec3(0.34, 0.47, 0.22), uShadow, 0.25);
  float speck = step(0.8, hash21(floor(sh.pt / 3.0)));
  return mix(c, mix(green, green * 0.8, speck), grown * 0.85);
}

// Free clouds: at most one per cell of the drifting sky, each a few puffs
// wide. Cover sets how many cells hold one, so clouds never shrink to specks.
// Mirrored in Atoll/Render/Shaders/Terrain.msl.

/** The cloud in one cell: centre, then size (0 for clear sky). */
vec3 cloudIn(vec2 cell, vec2 cellSize) {
  if (hash21(cell + vec2(11.0, 29.0)) >= sqrt(uCloudCover)) return vec3(0.0);
  vec2 jitter = vec2(hash21(cell + vec2(3.0, 17.0)), hash21(cell + vec2(43.0, 7.0))) - 0.5;
  return vec3((cell + 0.5 + jitter * 0.35) * cellSize, mix(0.85, 1.2, hash21(cell + vec2(5.0, 71.0))));
}

/** Depth inside a cloud in points, negative outside. q runs from its centre, x along its length. */
float cloudDepth(vec2 q, float size, vec2 cell) {
  if (size <= 0.0) return -99.0;
  q /= size;
  if (hash21(cell + vec2(19.0, 2.0)) > 0.5) q.x = -q.x;
  float d = 25.0 - length(q - vec2(-3.0, -3.0));
  d = max(d, 18.0 - length(q - vec2(-27.0, 5.0)));
  d = max(d, 20.0 - length(q - vec2(22.0, 5.0)));
  d = max(d, 11.0 - length(q - vec2(39.0, 9.0)));
  return d * size;
}

/** Tufts of grass, three cells wide, whose tips lean over as a gust passes. */
vec3 tufts(vec3 ground, float gust, Shade sh) {
  vec2 plot = floor(sh.cell / 8.0);
  float h = hash21(plot + floor(uSeedOffset));
  if (h > 0.22) return ground;
  vec2 o = sh.cell - plot * 8.0 - floor(vec2(fract(h * 171.0), fract(h * 113.0)) * 5.0);
  float lean = step(0.35, gust);
  if (o.y == 0.0 && (o.x == lean || o.x == 2.0 + lean)) return mix(ground, uAccent, 0.75 - 0.55 * uNightness);
  if (o.y == 1.0 && (o.x == 0.0 || o.x == 2.0)) return mix(ground, uAccent, 0.4 - 0.3 * uNightness);
  if (o.y == 1.0 && o.x == 1.0) return mix(ground, uShadow, 0.25);
  return ground;
}

vec3 shadeCanopy(Shade sh, float sShadow) {
  float s = sh.s, t = sh.t;
  vec2 pt = sh.pt;
  float m = fbm(pt / 160.0) * 0.5 + 0.5;
  vec3 ground = mix(uNear, uFar, qz(m, 3.0, sh));
  float gust = snoise(vec2(pt.x - t * 40.0, pt.y * 1.6 - t * 8.0) / 220.0);
  ground = mix(ground, uAccent, qz(smoothstep(0.55, 0.9, gust), 2.0, sh) * 0.22);
  if (sh.pixel) ground = tufts(ground, gust, sh);

  vec2 wind = vec2(t * 6.0, t * 2.0);
  vec2 cellSize = vec2(230.0, 170.0);
  float freeC = 0.0, puff = 0.0, freeShadow = 0.0;
  for (int i = 0; i < 2; i++) {
    // First the cloud here, then the one whose shadow falls here.
    vec2 sky = pt - wind - (i == 0 ? vec2(0.0) : vec2(14.0, 18.0));
    vec2 cell = floor(sky / cellSize);
    vec3 cloud = cloudIn(cell, cellSize);
    float depth = cloudDepth(sky - cloud.xy, cloud.z, cell);
    if (depth <= 0.0) continue;
    // The whole cloud fades by how close its centre is to an icon, so none is cut in half.
    float centre = sampleS((cloud.xy + wind - uSeedOffset) * uScale);
    float mask = edgeMask(-depth, 0.0, 1.5, sh) * smoothstep(75.0, 125.0, centre);
    if (i == 0) {
      freeC = mask;
      puff = qz(smoothstep(0.0, 14.0, depth), 2.0, sh);
    } else {
      freeShadow = mask;
    }
  }

  float shadow = max(edgeMask(sShadow, 2.0, 6.0, sh), freeShadow * 0.8);
  ground = mix(ground, uShadow, shadow * 0.32);

  vec3 c;
  if (s <= uBandPlate) {
    c = uPlate;
  } else if (s <= 0.0) {
    c = mix(uPlate, uEdge, qz(smoothstep(uBandPlate, 0.0, s), 2.0, sh));
    c = mix(c, uLine, edgeMask(-s, 3.0, 3.0, sh) * 0.4);
    if (s > uBandPlate * 0.6) c = rimLight(c, uLine, uShadow, sh);
  } else {
    c = mix(ground, uLine, edgeMask(s, 1.2, 1.2, sh) * 0.6);
  }
  vec3 freeColor = mix(uEdge, uLine, 0.45 + 0.35 * puff);
  return mix(c, freeColor, freeC * 0.95);
}

/** One of five flat tones for a point v (in radii) on a round crown lit from the upper left. */
vec3 crownTone(vec2 v, float leaf, float id, bool covered) {
  vec3 n = vec3(v, sqrt(max(0.0, 1.0 - dot(v, v))));
  float light = dot(n, vec3(-0.42, -0.62, 0.66)) + leaf * 0.17 + (id - 0.5) * 0.24;
  if (covered) light -= 0.45;
  if (light < 0.08) return mix(uShadow, uFar, 0.3);
  if (light < 0.42) return mix(uShadow, uFar, 0.72);
  if (light < 0.74) return mix(uFar, uNear, 0.3 * id);
  if (light < 0.98) return uNear;
  // By night the accent is moonlight: only a hint of it reaches the leaves.
  return mix(uNear, uAccent, 0.5 - 0.42 * uNightness);
}

/**
 * Pixel-art treetops: round crowns that overlap from back to front, each lit
 * from the upper left in five flat tones with a leafy edge. A gust crossing
 * the forest nudges whole crowns one cell over.
 */
vec3 crowns(Shade sh) {
  const float grid = 32.0;
  vec2 home = floor(sh.pt / grid);
  float leaf = snoise(sh.cell / 2.6);
  float front = -1e9, cover = -1e9, id = 0.0;
  vec2 v = vec2(0.0);
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      vec2 cc = home + vec2(float(x), float(y));
      float h = hash21(cc);
      vec2 at = (cc + 0.2 + 0.6 * vec2(h, hash21(cc + vec2(4096.0, 0.0)))) * grid;
      at.x += step(0.72, sin(sh.t * 1.3 - (at.x + at.y * 0.4) / 110.0 + h * 1.5)) * uPixelCell;
      float radius = grid * (0.66 + 0.24 * fract(h * 57.0));
      vec2 d = sh.pt - at;
      float gap = length(d) - radius - leaf * 2.6;
      if (gap <= 0.0 && at.y > front) { front = at.y; v = d / radius; id = fract(h * 91.0); }
      // Crowns nearer the viewer shade the ones behind them.
      if (gap > 0.0 && gap < uPixelCell * 1.5) cover = max(cover, at.y);
    }
  }
  if (front < -1e8) return uShadow;
  return crownTone(v, leaf, id, cover > front);
}

vec3 shadeClearing(Shade sh) {
  float s = sh.s, t = sh.t;
  vec2 pt = sh.pt;
  if (s <= 0.0) {
    vec3 c = uPlate;
    c = mix(c, uShadow, qz(smoothstep(-22.0, 0.0, s), 3.0, sh) * 0.45);
    return c;
  }
  if (uStyle == 2) {
    vec2 w = pt + vec2(t * 3.0, 0.0);
    float wave = sin((w.x * 0.55 + w.y + 40.0 * snoise(w / 260.0)) / 26.0);
    float ripple = sin((w.x * 0.9 + w.y * 0.3 + 6.0 * snoise(w / 40.0)) / 4.5);
    vec3 col = mix(uFar, uNear, qz(smoothstep(-0.6, 0.9, wave), 3.0, sh));
    col = mix(col, uShadow, qz(smoothstep(0.75, 1.0, -wave), 2.0, sh) * 0.35);
    col = mix(col, uAccent, qz(smoothstep(0.85, 1.0, ripple), 2.0, sh) * 0.18);
    col = mix(col, uLine, edgeMask(s, 3.0, 3.0, sh) * 0.5);
    return col;
  }
  if (sh.pixel && uIso == 0) return mix(crowns(sh), uLine, step(s, uPixelCell) * (0.6 - 0.45 * uNightness));
  vec2 sway = vec2(sin(t * 0.6 + pt.y / 200.0), cos(t * 0.5 + pt.x / 230.0)) * 1.5;
  vec2 qp = (pt + sway) / 34.0;
  vec2 cell = floor(qp);
  float best = 10.0;
  float id = 0.0;
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      vec2 cc = cell + vec2(float(x), float(y));
      vec2 o = vec2(hash21(cc), hash21(cc + vec2(4096.0, 0.0)));
      float d = length(qp - cc - o);
      if (d < best) { best = d; id = hash21(cc + vec2(0.0, 4096.0)); }
    }
  }
  float crown = qz(smoothstep(0.9, 0.2, best), 3.0, sh);
  vec3 col = mix(uFar, uNear, crown * (0.6 + 0.4 * id));
  col = mix(col, uAccent, qz(smoothstep(0.35, 0.0, best), 2.0, sh) * 0.35 * id);
  col = mix(uShadow, col, 0.55 + 0.45 * crown);
  col = mix(col, uLine, edgeMask(s, 4.0, 4.0, sh) * 0.6);
  return col;
}

// ---- isometric: tile columns ray-cast along the 2:1 view

float gWind; // animation time, for clouds that drift tile by tile

float tileF(vec2 c) {
  if (c.x < 0.0 || c.y < 0.0 || c.x >= uTileN.x || c.y >= uTileN.y) return 999.0;
  vec3 b = floor(texelFetch(uTiles, ivec2(c), 0).rgb * 255.0 + 0.5);
  return (b.r * 65536.0 + b.g * 256.0 + b.b) / 16777215.0 * 4096.0 - 2048.0;
}

/** Coast distance between tile centres, for smooth bands. */
float tileFs(vec2 w) {
  vec2 g = (w - uOrigin) / uTile - 0.5;
  vec2 i = floor(g), f = fract(g);
  return mix(mix(tileF(i), tileF(i + vec2(1.0, 0.0)), f.x),
             mix(tileF(i + vec2(0.0, 1.0)), tileF(i + vec2(1.0, 1.0)), f.x), f.y);
}

/** Heights snap to whole pixel-art cells. */
float qh(float h) {
  return uPixelCell > 0.5 ? max(uPixelCell, floor(h / uPixelCell + 0.5) * uPixelCell) : h;
}

float isoUnit() { return max(uPixelCell, 2.0); }

/** Dune height: rolling crests that rise away from the clearing. Mirrored in iso.ts. */
float duneHeight(vec2 w, float f) {
  float roll = 0.5 + 0.5 * sin(w.x / 41.0 + 1.3) * sin(w.y / 33.0 + 0.7);
  return uTop * (0.45 + 0.55 * roll) * clamp(f / (3.0 * uTile), 0.35, 1.0);
}

/**
 * What stands on a tile, as (bottom, top) heights; top <= bottom is bare ground.
 * Shore: island, beach step, sea. Canopy: cloud slabs floating over the
 * ground. Clearing: open ground inside, trees or dunes rising around it.
 */
vec2 spanOf(vec2 c, float f) {
  if (uGenerator == 0) return vec2(0.0, f <= 0.0 ? uTop : (f <= uTile * 1.1 ? uBeach : 0.0));
  float k = isoUnit();
  if (uGenerator == 1) {
    if (f <= 0.0) {
      float bump = f > uBandPlate ? floor(hash21(c + vec2(31.0, 7.0)) * 2.99) * k : 0.0;
      return vec2(uTop - uSlab, uTop + bump);
    }
    if (uCloudCover > 0.001 && f > 60.0) {
      vec2 toSky = uSeedOffset - vec2(gWind * 6.0, gWind * 2.0);
      vec2 sky = uOrigin + (c + 0.5) * uTile + toSky;
      vec2 cell = floor(sky / 210.0);
      vec3 cloud = cloudIn(cell, vec2(210.0));
      vec2 d = sky - cloud.xy;
      // World (1, -1) runs along the screen, so clouds lie wide.
      vec2 along = vec2(d.x - d.y, d.x + d.y) * 0.7071;
      if (cloudDepth(along, cloud.z, cell) > 0.0) {
        // Near an icon the whole cloud shrinks a little, then quickly away, so none is cut in half.
        float centre = tileFs(cloud.xy - toSky);
        float size = cloud.z * (0.6 * smoothstep(68.0, 80.0, centre) + 0.4 * smoothstep(80.0, 130.0, centre));
        float depth = cloudDepth(along, size, cell);
        if (depth > 0.0) {
          float base = uTop + 3.0 * k;
          return vec2(base, base + uSlab + min(floor(depth / 9.0), 2.0) * k);
        }
      }
    }
    return vec2(0.0);
  }
  if (f <= 0.0) return vec2(0.0);
  if (uStyle == 2) return vec2(0.0, qh(duneHeight(uOrigin + (c + 0.5) * uTile, f)));
  return vec2(0.0, qh(uTop * (hash21(c + vec2(57.0, 3.0)) > 0.5 ? 1.0 : 0.75)));
}

bool solidAt(vec2 c) {
  vec2 sp = spanOf(c, tileF(c));
  return sp.y > sp.x;
}

struct IsoHit {
  float h;     // top of what was hit; 0 for the ground
  float y;     // height of the hit point
  vec2 c;      // tile
  int face;    // 0 top, 1 right-facing side (+x), 2 left-facing side (+y)
  float below; // where a side face ends
  float f;     // the tile's coast distance
};

/**
 * Walks the view ray down from the highest thing in the scene. The ground
 * point under screen point p at height y is W0 + (y, y), so the ray crosses
 * tiles towards -x, -y as it falls.
 */
IsoHit isoCast(vec2 W0) {
  IsoHit r;
  float y = uMaxH, prevTop = uMaxH;
  vec2 c = floor((W0 + vec2(uMaxH) - uOrigin) / uTile);
  int face = 0;
  for (int i = 0; i < 64; i++) {
    float f = tileF(c);
    vec2 sp = spanOf(c, f);
    vec2 lo = uOrigin + c * uTile;
    float yx = lo.x - W0.x, yy = lo.y - W0.y;
    float yExit = max(max(yx, yy), 0.0);
    r.c = c;
    r.f = f;
    if (sp.y > sp.x) {
      if (y <= sp.y && y >= sp.x) { // into the side, or starting on the top
        r.h = sp.y;
        r.y = y;
        r.face = i == 0 ? 0 : face;
        r.below = sp.x > 0.0 ? sp.x : min(prevTop, sp.y);
        return r;
      }
      if (sp.y < y && sp.y >= yExit) { // onto the top
        r.h = sp.y;
        r.y = sp.y;
        r.face = 0;
        r.below = sp.y;
        return r;
      }
    }
    if (yExit <= 0.0) break; // reached the ground in this tile
    y = yExit;
    prevTop = sp.y > sp.x ? sp.y : 0.0;
    if (yx >= yy) { c.x -= 1.0; face = 1; } else { c.y -= 1.0; face = 2; }
  }
  r.h = 0.0;
  r.y = 0.0;
  r.face = 0;
  r.below = 0.0;
  return r;
}

/** Distance in world points to the nearest raised neighbour across a tile edge. */
float landEdge(vec2 c, vec2 l) {
  float d = 99.0;
  if (solidAt(c + vec2(1.0, 0.0))) d = min(d, (1.0 - l.x) * uTile);
  if (solidAt(c - vec2(1.0, 0.0))) d = min(d, l.x * uTile);
  if (solidAt(c + vec2(0.0, 1.0))) d = min(d, (1.0 - l.y) * uTile);
  if (solidAt(c - vec2(0.0, 1.0))) d = min(d, l.y * uTile);
  return d;
}

/** A light rim along the top edges that face the viewer, where the next tile is lower. */
float frontRim(IsoHit hit, vec2 l, float line) {
  float fx = spanOf(hit.c + vec2(1.0, 0.0), tileF(hit.c + vec2(1.0, 0.0))).y < hit.h ? 1.0 : 0.0;
  float fy = spanOf(hit.c + vec2(0.0, 1.0), tileF(hit.c + vec2(0.0, 1.0))).y < hit.h ? 1.0 : 0.0;
  return max(fx * step(1.0 - line / uTile, l.x), fy * step(1.0 - line / uTile, l.y));
}

vec3 isoSide(IsoHit hit, vec2 l, vec2 w, Shade sh, float line) {
  bool lit = hit.face == 2;
  float along = hit.face == 1 ? l.y : l.x;
  float seam = sh.pixel ? step(along, line / uTile) : 1.0 - smoothstep(0.0, 1.0 / uTile, along);
  if (uGenerator == 1) { // cloud: soft, pale, darker underneath
    vec3 body = mix(uEdge, uLine, 0.35);
    vec3 c = mix(body, uShadow, lit ? 0.1 : 0.28);
    return mix(c, uShadow, step(hit.y - hit.below, line) * 0.18);
  }
  if (uGenerator == 2) {
    if (uStyle == 2) { // dune flank with wind ripples
      vec3 c = mix(uFar, uShadow, lit ? 0.12 : 0.38);
      return mix(c, uNear, step(0.8, fract(hit.y / max(2.0 * line, 3.0) + along * 0.5)) * 0.2);
    }
    vec3 c = mix(uFar, uShadow, lit ? 0.28 : 0.55);
    float leaf = step(0.62, hash21(floor(vec2(along * uTile, hit.y) / max(line, 1.5)) + hit.c * 17.0));
    c = mix(c, uNear, leaf * 0.28);
    return mix(c, uShadow, step(hit.y - hit.below, line) * 0.3);
  }
  bool onTop = hit.f <= 0.0;
  vec3 base = onTop ? uPlate : uEdge;
  vec3 c = lit ? mix(base, uShadow, 0.22) : mix(base, uShadow, 0.5);
  c = mix(c, uShadow, seam * 0.18);
  float period = max(uTop / 2.0, 3.0 * line);
  c = mix(c, uShadow, step(1.0 - line / period, fract(hit.y / period)) * 0.16 * step(line, hit.h - hit.y));
  c = mix(c, uEdge, step(hit.h - hit.y, line) * 0.55);
  return mix(c, uShadow, step(hit.y - hit.below, line) * 0.25);
}

vec3 isoTop(IsoHit hit, vec2 l, Shade sh, float line) {
  float rim = frontRim(hit, l, line);
  if (uGenerator == 1) {
    vec3 c;
    if (hit.f > 0.0) c = mix(uEdge, uLine, 0.7); // a free cloud
    else if (hit.f <= uBandPlate) return uPlate; // the label plate stays flat
    else c = mix(uPlate, uEdge, qz(smoothstep(uBandPlate, 0.0, hit.f), 2.0, sh));
    return mix(c, uLine, rim * 0.5);
  }
  if (uGenerator == 2) {
    Shade t = sh;
    t.s = max(hit.f, 6.0);
    return mix(shadeClearing(t), uAccent, rim * 0.18);
  }
  bool onTop = hit.f <= 0.0;
  if (onTop && hit.f <= uBandPlate) return uPlate;
  vec3 c = onTop ? mix(uPlate, uEdge, qz(smoothstep(uBandPlate, 0.0, hit.f), 2.0, sh)) : mix(uEdge, uLine, 0.12);
  return mix(c, uLine, rim * 0.35);
}

vec3 isoGround(IsoHit hit, vec2 l, vec2 w, Shade sh) {
  float edge = landEdge(hit.c, l);
  if (uGenerator == 1) {
    vec2 pt = sh.pt;
    float m = fbm(pt / 160.0) * 0.5 + 0.5;
    vec3 g = mix(uNear, uFar, qz(m, 3.0, sh));
    float gust = snoise(vec2(pt.x - sh.t * 40.0, pt.y * 1.6 - sh.t * 8.0) / 220.0);
    g = mix(g, uAccent, qz(smoothstep(0.55, 0.9, gust), 2.0, sh) * 0.22);
    // Noon shadow: straight under each cloud, so the gap shows how high it floats.
    vec2 sp = spanOf(hit.c, hit.f);
    return mix(g, uShadow, (sp.y > sp.x ? 1.0 : 0.0) * 0.32);
  }
  if (uGenerator == 2) {
    vec3 c = mix(uPlate, uShadow, qz(smoothstep(-22.0, 0.0, hit.f), 3.0, sh) * 0.45);
    return mix(c, uShadow, edgeMask(edge, uTile * 0.5, 4.0, sh) * 0.25);
  }
  float fs = tileFs(w);
  Shade ws = sh;
  ws.s = max(fs, uBandLine + 3.5);
  vec3 c = shadeShore(ws);
  float breathe = 0.7 + 0.3 * sin(sh.t * 1.1 + snoise(sh.pt / 80.0) * 2.5);
  c = mix(c, uShadow, edgeMask(edge, uBandLine * 1.6, 3.0, sh) * 0.12);
  return mix(c, uLine, edgeMask(edge, uBandLine * 0.45 * breathe, 1.0, sh));
}

/**
 * Pixel-art forest seen from the side: every tree is a round crown on a short
 * trunk, standing on the ground and hiding what is behind it. No crown rises
 * above uTop or leans into the clearing, so labels keep their room.
 */
vec3 isoForest(vec2 W0, float f, float fs, Shade sh) {
  float cell = uPixelCell;
  float size = clamp(uTop * 0.56, 5.0, 15.0);
  float grid = size * 1.6;
  float lift = uTop - size * 1.1;
  float leaf = snoise(sh.cell / 2.6);
  vec3 floorColor = mix(uShadow, uFar, 0.3 + 0.22 * step(0.3, leaf));
  vec3 ground = f <= 0.0 ? mix(uPlate, uShadow, qz(smoothstep(-22.0, 0.0, fs), 3.0, sh) * 0.45) : floorColor;
  float front = -1e9, cover = -1e9, id = 0.0, shade = 0.0;
  vec2 v = vec2(0.0);
  bool trunk = false;
  vec2 home = floor((W0 + lift + uSeedOffset) / grid);
  for (int y = -2; y <= 2; y++) {
    for (int x = -2; x <= 2; x++) {
      vec2 cc = home + vec2(float(x), float(y));
      float h = hash21(cc);
      vec2 at = (cc + 0.2 + 0.6 * vec2(h, hash21(cc + vec2(4096.0, 0.0)))) * grid - uSeedOffset;
      // From the tree's foot to this point, on screen, in points; up is negative.
      vec2 d = vec2((W0.x - W0.y) - (at.x - at.y), (W0.x + W0.y - at.x - at.y) * 0.5);
      float radius = size * (0.78 + 0.22 * fract(h * 57.0));
      if (abs(d.x) > radius + cell * 3.0 || d.y > cell * 3.0 + radius || d.y < -uTop - cell * 3.0) continue;
      if (tileF(floor((at - uOrigin) / uTile)) < radius * 0.75) continue;
      float depth = at.x + at.y;
      shade = max(shade, step(length(d / vec2(radius, radius * 0.5) - vec2(0.35, 0.2)), 1.0));
      if (abs(d.x) < cell && d.y <= 0.0 && d.y > -lift && depth > front) { front = depth; trunk = true; }
      d.y += lift;
      d.x -= step(0.72, sin(sh.t * 1.3 - depth / 110.0 + h * 1.5)) * cell;
      float gap = length(d) - radius - min(leaf * 2.2, 0.0);
      if (gap <= 0.0 && depth > front) { front = depth; trunk = false; v = d / radius; id = fract(h * 91.0); }
      if (gap > 0.0 && gap < cell * 1.5) cover = max(cover, depth);
    }
  }
  if (front < -1e8) return mix(ground, uShadow, shade * 0.35);
  if (trunk) return mix(uShadow, vec3(0.36, 0.25, 0.17), 0.45);
  return crownTone(v, leaf, id, cover > front);
}

vec3 shadeIso(inout Shade sh, vec2 spx) {
  gWind = sh.t;
  vec2 p = spx / uScale;
  vec2 W0 = vec2(p.y + p.x * 0.5, p.y - p.x * 0.5);
  if (sh.pixel && uGenerator == 2 && uStyle != 2) {
    float f = tileF(floor((W0 - uOrigin) / uTile));
    sh.pt = W0 + uSeedOffset;
    sh.s = f;
    return fireflies(isoForest(W0, f, tileFs(W0), sh), sh, spx);
  }
  IsoHit hit = isoCast(W0);
  vec2 w = W0 + vec2(hit.y);
  vec2 l = (w - uOrigin) / uTile - hit.c;
  sh.pt = w + uSeedOffset;
  float line = max(uPixelCell, 1.25);
  vec3 c;
  if (hit.face != 0) c = isoSide(hit, l, w, sh, line);
  else if (hit.h > 0.0) c = isoTop(hit, l, sh, line);
  else c = isoGround(hit, l, w, sh);
  // Ripples and fireflies: only on bare ground or water, by coast distance.
  bool bare = hit.face == 0 && hit.h <= 0.0;
  sh.s = bare ? (uGenerator == 0 ? max(tileFs(w), 0.5) : hit.f) : -1.0;
  if (uGenerator != 0) c = fireflies(c, sh, spx);
  return c;
}

void main() {
  vec2 px = vec2(gl_FragCoord.x, float(textureSize(uDetail, 0).y) - gl_FragCoord.y);
  Shade sh;
  sh.pixel = uTexel > 1.0;
  vec2 cell = floor(px);
  vec2 spx = px * uTexel;
  sh.cell = cell;
  sh.s = sampleS(spx);
  sh.slope = 0.0;
  if (sh.pixel && uIso == 0 && sh.s > uBandPlate && sh.s <= 0.0) {
    sh.slope = (sampleS(spx - 2.0 * uTexel) - sampleS(spx + 2.0 * uTexel)) / (5.6 * uPixelCell);
  }
  sh.pt = spx / uScale + uSeedOffset;
  float time = uAnimate == 1 ? uTime : 0.0;
  sh.t = sh.pixel ? floor(time * 8.0) / 8.0 : time;
  sh.dither = sh.pixel ? 0.5 + 0.34 * snoise(cell / 2.9) : 0.5;

  vec3 c;
  if (uIso == 1) {
    c = shadeIso(sh, spx);
  } else if (uGenerator == 1) {
    float sShadow = sampleS(spx - vec2(14.0, 18.0) * uScale);
    c = fireflies(shadeCanopy(sh, sShadow), sh, spx);
  } else if (uGenerator == 2) {
    c = fireflies(shadeClearing(sh), sh, spx);
  } else {
    c = shadeShore(sh);
    if (uMossCount > 0) c = mossOver(c, sh, spx);
  }

  if (sh.s > 0.0) {
    for (int i = 0; i < uRippleCount; i++) {
      vec4 a = uRippleA[i];
      vec4 b = uRippleB[i];
      float age = a.z, sgn = a.w, base = b.x, speed = b.y, life = b.z, strength = b.w;
      if (age >= life) continue;
      float d = length(spx - a.xy) / uScale;
      float travel = speed * life * 0.8;
      float radius = sgn > 0.0 ? base + age * speed : base + travel - age * speed;
      float ring = edgeMask(abs(d - radius), 1.5 + 1.5 * strength, 1.5, sh);
      float fade = 1.0 - age / life;
      c = mix(c, uLine, ring * fade * fade * 0.75 * strength);
    }
  }
  outColor = vec4(c * uBrightness, 1.0);
}
`;

export const SPRITE_VERT = /* glsl */ `#version 300 es
uniform vec2 uViewport;
uniform vec2 uCenter;
uniform float uHalf; // pixels
out vec2 vCorner;
void main() {
  vec2 corner = vec2((gl_VertexID & 1) == 1 ? 1.0 : -1.0, (gl_VertexID & 2) == 2 ? 1.0 : -1.0);
  vec2 px = uCenter + corner * uHalf;
  gl_Position = vec4(px.x / uViewport.x * 2.0 - 1.0, 1.0 - px.y / uViewport.y * 2.0, 0.0, 1.0);
}
`;

export const SPRITE_FRAG = /* glsl */ `${COMMON}
uniform vec2 uViewport;
uniform vec2 uCenter;
uniform float uHeading;
uniform float uSpriteScale;
uniform float uPhase;
uniform int uKind;
uniform float uAlpha;
uniform float uCellPx;
uniform float uNightness;
uniform int uIso;
uniform float uZTop;  // model height, points
uniform float uModelScale;
uniform sampler2D uDetail; // the coast field: the lighthouse beam lights water only
out vec4 outColor;

/** Coast distance in points at a y-down pixel, from the baked field. */
float coastAt(vec2 px) {
  ivec2 sz = textureSize(uDetail, 0);
  ivec2 c = ivec2(clamp(vec2(px.x, uViewport.y - px.y) * vec2(sz) / uViewport, vec2(0.0), vec2(sz - 1)));
  vec3 b = floor(texelFetch(uDetail, c, 0).rgb * 255.0 + 0.5);
  return (b.r * 65536.0 + b.g * 256.0 + b.b) / 16777215.0 * 4096.0 - 2048.0;
}

float sdBox2(vec2 p, vec2 h) {
  vec2 q = abs(p) - h;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
}

float sdEllipse(vec2 p, vec2 r) {
  float k = length(p / r);
  return (k - 1.0) * min(r.x, r.y);
}

float sdSegment(vec2 p, vec2 a, vec2 b) {
  vec2 pa = p - a, ba = b - a;
  float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
  return length(pa - ba * h);
}

vec4 over(vec4 dst, vec3 color, float d, bool pixel) {
  float a = pixel ? step(d, 0.0) : 1.0 - smoothstep(-0.5, 0.5, d);
  return vec4(mix(dst.rgb, color, a), max(dst.a, a));
}

/** over() at partial opacity, for foam and shadows drawn on top of something already there. */
vec4 overA(vec4 dst, vec3 color, float d, bool pixel, float alpha) {
  float a = (pixel ? step(d, 0.0) : 1.0 - smoothstep(-0.5, 0.5, d)) * alpha;
  return vec4(mix(dst.rgb, color, a), max(dst.a, a));
}

// ---- isometric models. m is model space in points: x forward, y to the
// side, z up. Each returns a colour with a = 1 where the model is solid.

bool ell(vec3 q, vec3 r) { return length(q / r) <= 1.0; }
bool ell2(vec2 q, vec2 r) { return length(q / r) <= 1.0; }
vec4 solid(vec3 c) { return vec4(c, 1.0); }
const vec4 NONE = vec4(0.0);

vec4 mKayak(vec3 m, float ph) {
  float a = sin(ph * 3.2) * 0.9;
  vec2 dir = vec2(sin(a), cos(a));
  vec2 q = m.xy - vec2(-0.5, 0.0);
  float t = dot(q, dir), side = abs(dot(q, vec2(-dir.y, dir.x)));
  float zp = 6.8 + t * 0.22;
  if (abs(t) < 9.5 && abs(m.z - zp) < 0.6) {
    if (abs(t) > 6.5 && side < 1.6) return solid(vec3(0.98, 0.86, 0.38));
    if (side < 0.5) return solid(vec3(0.32, 0.32, 0.35));
  }
  if (length(vec3(m.xy - vec2(-0.3, 0.0), m.z - 9.6)) <= 1.8) return solid(vec3(0.95, 0.78, 0.62));
  if (m.z > 2.6 && m.z <= 8.0 && length(q) <= 2.4 - 0.1 * (m.z - 2.6)) return solid(vec3(0.14, 0.18, 0.28));
  if (m.z <= 2.6 && ell2(m.xy, vec2(13.0, 3.4 * (0.6 + 0.4 * m.z / 2.6)))) return solid(vec3(0.95, 0.38, 0.2));
  if (m.z <= 3.2 && ell2(m.xy, vec2(12.0, 3.0)) && !ell2(q, vec2(3.6, 2.3))) return solid(vec3(0.8, 0.3, 0.15));
  return NONE;
}

vec4 mSailboat(vec3 m, float ph) {
  float sway = sin(ph * 0.8) * 0.12;
  float y = m.y - sway * (m.z - 3.0);
  if (m.z >= 21.5 && m.z <= 23.5 && m.x > 1.5 && m.x < 4.5 && abs(y) < 0.5) return solid(vec3(0.9, 0.3, 0.3));
  if (m.z >= 3.0 && m.z <= 24.0 && length(vec2(m.x - 1.5, y)) < 0.6) return solid(vec3(0.3, 0.24, 0.2));
  if (abs(y) < 0.7 && m.x > -7.0 && m.x < 1.0 && m.z >= 4.5 && m.z <= 4.5 + 18.5 * (m.x + 7.0) / 8.0)
    return solid(vec3(0.98, 0.97, 0.93));
  if (m.z <= 3.0 && ell2(m.xy, vec2(11.0, 3.6 * (0.55 + 0.45 * m.z / 3.0)))) return solid(vec3(0.55, 0.32, 0.2));
  if (m.z <= 3.6 && ell2(m.xy, vec2(10.4, 3.2))) return solid(vec3(0.78, 0.6, 0.4));
  return NONE;
}

vec4 mDuck(vec3 m, float ph) {
  m.z -= sin(ph * 2.0) * 0.3;
  if (ell(m - vec3(8.3, 0.0, 5.6), vec3(1.7, 0.9, 0.6))) return solid(vec3(0.95, 0.65, 0.2));
  if (length(m - vec3(5.5, 0.0, 6.0)) <= 2.6) return solid(vec3(0.15, 0.45, 0.25));
  vec3 a = vec3(4.0, 0.0, 3.0), b = vec3(5.5, 0.0, 5.5);
  vec3 pa = m - a, ba = b - a;
  if (length(pa - ba * clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0)) <= 1.3) return solid(vec3(0.15, 0.45, 0.25));
  if (ell(m - vec3(0.0, 0.0, 1.8), vec3(7.0, 4.5, 3.0))) return solid(abs(m.y) > 2.6 && m.z > 2.2 ? vec3(0.62, 0.5, 0.38) : vec3(0.55, 0.42, 0.3));
  return NONE;
}

vec4 mSeal(vec3 m, float ph) {
  m.z -= sin(ph * 1.6) * 0.4;
  vec3 dark = vec3(0.08, 0.08, 0.1);
  if (length(m - vec3(11.6, 0.0, 3.9)) <= 0.6) return solid(dark);
  if (length(m - vec3(10.6, 1.3, 4.7)) <= 0.6 || length(m - vec3(10.6, -1.3, 4.7)) <= 0.6) return solid(dark);
  if (length(m - vec3(8.5, 0.0, 3.8)) <= 3.2) return solid(vec3(0.5, 0.52, 0.56));
  if (ell(m - vec3(0.0, 0.0, 1.4), vec3(9.5, 4.4, 3.0))) return solid(vec3(0.42, 0.44, 0.48));
  if (m.z <= 1.1 && (ell2(m.xy - vec2(-2.0, 5.2), vec2(3.0, 1.3)) || ell2(m.xy - vec2(-2.0, -5.2), vec2(3.0, 1.3))
      || ell2(m.xy - vec2(-10.5, 0.0), vec2(2.0, 2.8)))) return solid(vec3(0.36, 0.38, 0.42));
  return NONE;
}

vec4 mKoi(vec3 m, float ph) {
  if (m.z > 1.6) return NONE;
  float swish = sin(ph * 6.0) * 2.5;
  vec2 tail = m.xy - vec2(-9.0, swish * 0.6);
  if (m.z < 0.8 && max(abs(tail.y) - (tail.x + 4.0) * 0.8, max(tail.x, -tail.x - 4.0)) <= 0.0) return solid(vec3(0.97, 0.45, 0.18));
  vec2 b = m.xy - vec2(0.0, swish * 0.15);
  if (!ell2(b, vec2(8.0, 2.8 * (1.0 - 0.3 * m.z)))) return NONE;
  if (length(m.xy - vec2(1.5, 0.6)) < 1.5 || length(m.xy - vec2(-3.5, -0.8)) < 1.1) return solid(vec3(0.99, 0.97, 0.93));
  return solid(vec3(0.97, 0.52, 0.2));
}

vec4 mTurtle(vec3 m, float ph) {
  float paddle = sin(ph * 2.4) * 1.5;
  vec3 skin = vec3(0.45, 0.6, 0.38);
  if (length(m - vec3(8.2, 0.0, 1.4)) <= 2.3) return solid(skin);
  if (ell(m - vec3(0.0, 0.0, 0.3), vec3(7.0, 5.8, 3.6)))
    return solid(m.z > 2.6 && fract((m.x + 7.0) / 4.6) > 0.12 && fract((m.y + 5.8) / 3.9) > 0.12 ? vec3(0.36, 0.52, 0.3) : vec3(0.28, 0.42, 0.24));
  if (m.z <= 0.9 && (ell2(m.xy - vec2(4.0 + paddle * 0.3, 6.5), vec2(3.0, 1.4)) || ell2(m.xy - vec2(4.0 + paddle * 0.3, -6.5), vec2(3.0, 1.4))
      || ell2(m.xy - vec2(-5.0 - paddle * 0.3, 4.8), vec2(2.0, 1.1)) || ell2(m.xy - vec2(-5.0 - paddle * 0.3, -4.8), vec2(2.0, 1.1))))
    return solid(skin);
  return NONE;
}

vec4 mRock(vec3 m, float ph) {
  float a = atan(m.y, m.x);
  float r = 7.0 + 1.3 * sin(a * 3.0 + ph) + 0.8 * sin(a * 5.0 + ph * 2.0);
  float zH = 6.0 + 2.0 * fract(ph * 0.37);
  float k = m.z / zH;
  if (k > 1.0 || length(m.xy) > r * sqrt(max(0.0, 1.0 - k * k))) return NONE;
  return solid(mix(vec3(0.46, 0.46, 0.44), vec3(0.64, 0.63, 0.6), step(0.75, k)));
}

vec4 mPalm(vec3 m, float ph) {
  float sway = sin(ph * 1.1) * 0.12;
  vec3 top = vec3(4.9, 0.0, 18.5);
  vec2 q = m.xy - top.xy;
  for (int i = 0; i < 6; i++) {
    float a = float(i) * 1.047 + sway;
    vec2 dir = vec2(cos(a), sin(a));
    float t = dot(q, dir), side = abs(dot(q, vec2(-dir.y, dir.x)));
    if (t < 0.0 || t > 11.0) continue;
    float zf = top.z + 1.2 - 0.055 * t * t;
    if (abs(m.z - zf) < 0.8 && side < 0.4 + 2.2 * sin(3.1416 * t / 11.0))
      return solid(side < 0.45 ? vec3(0.3, 0.6, 0.3) : vec3(0.2, 0.5, 0.25));
  }
  if (length(m - top - vec3(0.7, 0.7, -1.2)) < 1.0 || length(m - top - vec3(-0.6, 0.8, -1.4)) < 1.0
      || length(m - top - vec3(0.2, -0.9, -1.3)) < 1.0) return solid(vec3(0.4, 0.28, 0.15));
  if (m.z <= 18.5 && length(m.xy - vec2(0.0145 * m.z * m.z, 0.0)) <= 1.7 - m.z * 0.03)
    return solid(fract(m.z / 2.0) < 0.25 ? vec3(0.42, 0.3, 0.17) : vec3(0.55, 0.4, 0.23));
  return NONE;
}

vec4 mIceberg(vec3 m, float ph) {
  float a = atan(m.y, m.x);
  float r = 11.0 + 2.0 * sin(a * 4.0 + ph) + 1.2 * sin(a * 7.0 + ph * 3.0);
  if (m.z > 11.0 || length(m.xy) > r * (1.0 - 0.2 * floor(m.z / 3.0))) return NONE;
  return solid(fract(m.z / 3.0) < 0.2 ? vec3(0.78, 0.9, 0.97) : vec3(0.92, 0.97, 1.0));
}

vec4 mCoral(vec3 m, float ph) {
  for (int i = 0; i < 5; i++) {
    float fi = float(i);
    vec2 o = vec2(cos(fi * 1.3 + ph), sin(fi * 2.1 + ph)) * 4.5;
    float zi = 2.0 + 3.0 * fract(fi * 0.37 + ph * 0.1);
    if (m.z <= zi && length(m.xy - o) < (3.0 - fi * 0.3) * (1.0 - 0.35 * m.z / zi))
      return solid(fract(ph * 0.21 + fi * 0.37) > 0.5 ? vec3(0.98, 0.5, 0.45) : vec3(0.98, 0.7, 0.35));
  }
  return NONE;
}

vec4 mLily(vec3 m, float ph) {
  if (fract(ph * 0.37) > 0.5) {
    vec3 f = m - vec3(-1.5, -1.0, 0.6);
    if (f.z >= 0.0 && f.z <= 1.0 && length(f.xy) < 0.8) return solid(vec3(0.99, 0.9, 0.5));
    if (f.z >= 0.0 && f.z <= 2.4 && length(f.xy) < 2.2 * (1.0 - f.z / 3.0) && length(f.xy) > 0.6) return solid(vec3(0.98, 0.72, 0.84));
  }
  float a = atan(m.y, m.x);
  if (m.z <= 0.6 && length(m.xy) < 7.0 && abs(a - 0.4) > 0.28)
    return solid(length(m.xy) < 4.5 ? vec3(0.36, 0.63, 0.34) : vec3(0.3, 0.55, 0.3));
  return NONE;
}

vec4 mReeds(vec3 m, float ph) {
  for (int i = 0; i < 4; i++) {
    float fi = float(i);
    float h = 12.0 - fi * 1.4;
    if (m.z > h) continue;
    vec2 base = vec2(-4.5 + fi * 3.0, (mod(fi, 2.0) * 2.0 - 1.0) * 1.5);
    vec2 c = base + vec2(sin(ph * 1.3 + fi) * 1.2 * m.z / h, 0.0);
    float d = length(m.xy - c);
    if (m.z > h - 3.0 && d < 1.0) return solid(vec3(0.45, 0.3, 0.18));
    if (d < 0.5) return solid(vec3(0.35, 0.52, 0.28));
  }
  return NONE;
}

float sdSeg3(vec3 p, vec3 a, vec3 b) {
  vec3 pa = p - a, ba = b - a;
  return length(pa - ba * clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0));
}

vec4 mKiteFlier(vec3 m, float ph) {
  vec3 kite = vec3(-22.0, -10.0, 30.0) + vec3(sin(ph * 0.9), 0.0, cos(ph * 1.3)) * 2.0;
  vec3 q = m - kite;
  // The kite faces the flier: a diamond standing in the x-z plane.
  if (abs(q.y) < 0.7 && abs(q.x) / 6.0 + abs(q.z) / 9.0 <= 1.0) return solid(q.z > 0.0 ? vec3(0.95, 0.3, 0.35) : vec3(0.98, 0.8, 0.25));
  for (int i = 1; i <= 3; i++) {
    float fi = float(i);
    if (length(q - vec3(sin(ph * 2.0 + fi) * 1.5, 0.0, -9.0 - fi * 2.6)) < 0.9) return solid(vec3(0.9, 0.3, 0.35));
  }
  if (sdSeg3(m, vec3(1.0, -1.2, 7.5), kite) < 0.3) return solid(vec3(0.15));
  if (length(m - vec3(0.0, 0.0, 10.6)) <= 1.7) return solid(vec3(0.95, 0.8, 0.65));
  if (m.z > 4.0 && m.z <= 9.0 && length(m.xy) <= 1.9) return solid(vec3(0.2, 0.25, 0.4));
  if (sdSeg3(m, vec3(0.3, -1.6, 8.2), vec3(1.0, -1.2, 7.5) + vec3(0.0, 0.0, 0.0)) < 0.6) return solid(vec3(0.2, 0.25, 0.4));
  float stride = sin(ph * 6.0) * 0.8;
  if (m.z <= 4.0 && (length(m.xy - vec2(stride, 0.9)) <= 0.7 || length(m.xy - vec2(-stride, -0.9)) <= 0.7)) return solid(vec3(0.3, 0.28, 0.25));
  return NONE;
}

vec2 birdAt(int i, float ph) {
  float fi = float(i);
  return vec2(-fi * 9.0, i == 1 ? 7.0 : (i == 2 ? -7.0 : 0.0)) + vec2(0.0, sin(ph * 0.7 + fi) * 0.8);
}

vec4 mBirds(vec3 m, float ph) {
  for (int i = 0; i < 3; i++) {
    float fi = float(i);
    vec3 q = m - vec3(birdAt(i, ph), 30.0 + fi * 1.5);
    if (ell(q, vec3(2.4, 0.9, 0.8))) return solid(vec3(0.2, 0.22, 0.3));
    float flap = sin(ph * 7.0 + fi);
    float span = abs(q.y);
    if (span < 5.5 && abs(q.z - flap * span * 0.45) < 0.55 && abs(q.x + span * 0.25) < 1.5 * (1.0 - span / 6.5))
      return solid(vec3(0.15, 0.18, 0.25));
  }
  return NONE;
}

vec4 mButterflies(vec3 m, float ph) {
  for (int i = 0; i < 2; i++) {
    float fi = float(i);
    vec3 o = vec3(fi * -12.0 + sin(ph * 2.0 + fi) * 2.0, fi * 7.0 + cos(ph * 1.7) * 2.0, 8.0 + fi * 2.0 + sin(ph * 3.0 + fi) * 1.2);
    vec3 q = m - o;
    if (ell(q, vec3(2.4, 0.5, 0.5))) return solid(vec3(0.15, 0.12, 0.1));
    float a = (0.25 + 0.75 * abs(sin(ph * 9.0 + fi * 1.3))) * 1.4; // wing lift
    for (int s = -1; s <= 1; s += 2) {
      float sy = float(s);
      float r = q.y * sy * cos(a) + q.z * sin(a);
      float off = -q.y * sy * sin(a) + q.z * cos(a);
      if (r > 0.0 && abs(off) < 0.5 && ell2(vec2(q.x, r - 2.8), vec2(2.6, 2.8)))
        return solid(i == 0 ? vec3(0.99, 0.82, 0.25) : vec3(0.45, 0.7, 0.98));
    }
  }
  return NONE;
}

vec3 driftAt(int i, float ph) {
  float fi = float(i);
  return vec3(sin(ph * 0.6 + fi * 2.4) * 14.0, cos(ph * 0.45 + fi * 1.7) * 12.0, 10.0 + 6.0 * sin(ph * 0.7 + fi * 1.9));
}

/** Leaves and petals tumbling on the wind, high over the trees. */
vec4 mDrift(vec3 m, float ph, bool petals) {
  for (int i = 0; i < 5; i++) {
    float fi = float(i);
    if (!petals && i == 4) break;
    vec3 o = driftAt(i, ph);
    vec3 q = m - o;
    float spin = ph * (0.8 + fi * 0.35);
    vec2 r = vec2(q.x * cos(spin) - q.y * sin(spin), q.x * sin(spin) + q.y * cos(spin));
    float tilt = q.z - r.x * 0.35 * sin(spin * 1.3);
    vec2 size = petals ? vec2(3.8, 2.4) : vec2(4.4, 2.4);
    if (abs(tilt) < 0.6 && ell2(r, size)) {
      // A darker rim keeps them readable over canopy of the same hue.
      float rim = ell2(r, size - 1.1) ? 1.0 : 0.62;
      if (petals) return solid(mix(vec3(0.72, 0.3, 0.48), vec3(1.0, 0.92, 0.95), rim > 0.9 ? 1.0 : 0.0));
      vec3 leaf = fi < 1.0 ? vec3(0.93, 0.52, 0.16) : (fi < 2.0 ? vec3(0.82, 0.25, 0.12) : (fi < 3.0 ? vec3(0.96, 0.76, 0.26) : vec3(0.7, 0.36, 0.14)));
      return solid(leaf * rim);
    }
  }
  return NONE;
}

vec4 mTumbleweed(vec3 m, float ph) {
  vec3 q = m - vec3(0.0, 0.0, 5.0 + abs(sin(ph * 3.0)) * 1.5);
  float a = ph * 3.0;
  q = vec3(q.x * cos(a) + q.z * sin(a), q.y, -q.x * sin(a) + q.z * cos(a)); // rolls forward
  float r = length(q);
  if (r > 5.6) return NONE;
  vec3 n = q / max(r, 0.001);
  float twigs = max(step(0.86, abs(sin(n.x * 9.0 + n.y * 5.0))), step(0.86, abs(sin(n.y * 8.0 - n.z * 6.0))));
  if (abs(r - 5.0) < 0.7 && twigs > 0.5) return solid(vec3(0.62, 0.45, 0.25));
  if (r < 3.2 && step(0.9, abs(sin(n.z * 7.0 + n.x * 4.0))) > 0.5) return solid(vec3(0.5, 0.36, 0.2));
  return NONE;
}

vec4 mCat(vec3 m, float ph) {
  vec3 fur = vec3(0.91, 0.58, 0.29), stripe = vec3(0.74, 0.40, 0.17), paw = vec3(0.98, 0.94, 0.88);
  float gait = sin(ph * 8.0);
  float swish = sin(ph * 2.2) * 3.0;
  vec3 hd = vec3(8.6, 0.0, 8.2 + sin(ph * 4.0) * 0.2);
  float glow = smoothstep(0.35, 0.85, uNightness);
  vec3 eye = mix(vec3(0.2, 0.25, 0.12), vec3(0.8, 1.0, 0.45) / (1.0 - 0.4 * uNightness), glow);
  if (length(m - hd - vec3(3.1, 1.3, 0.6)) < 0.7 || length(m - hd - vec3(3.1, -1.3, 0.6)) < 0.7) return solid(eye);
  if (length(m - hd - vec3(3.6, 0.0, -0.4)) < 0.5) return solid(vec3(0.93, 0.55, 0.6));
  for (int s = -1; s <= 1; s += 2) { // ears
    vec3 e = m - hd - vec3(0.4, float(s) * 1.9, 2.6);
    if (e.z >= 0.0 && e.z < 2.4 && length(e.xy) < 1.2 * (1.0 - e.z / 2.4)) return solid(fur);
  }
  if (length(m - hd) <= 3.4) return solid(m.z > hd.z + 2.2 ? stripe : fur);
  vec3 t0 = vec3(-6.5, 0.0, 6.0), t1 = vec3(-11.0, swish * 0.5, 9.5), t2 = vec3(-12.5, swish, 13.5);
  float tail = min(sdSeg3(m, t0, t1), sdSeg3(m, t1, t2));
  if (tail < 1.1) return solid(length(m - t2) < 2.0 ? stripe : fur);
  vec3 b = m - vec3(0.0, 0.0, 5.6);
  if (ell(b, vec3(7.5, 3.9, 2.9))) return solid(sin(m.x * 1.5 + 1.0) > 0.45 && b.z > 0.0 ? stripe : fur);
  for (int i = 0; i < 4; i++) {
    float sx = i < 2 ? 4.5 : -4.0, sy = (i % 2 == 0) ? 2.4 : -2.4;
    float step0 = (i == 0 || i == 3) ? gait : -gait;
    vec2 foot = vec2(sx + step0 * 1.2, sy);
    if (m.z <= 4.5 && length(m.xy - foot) <= 1.15) return solid(m.z < 1.2 ? paw : fur);
  }
  return NONE;
}

vec4 mFlower(vec3 m, float ph) {
  float f = fract(ph * 0.31);
  vec3 col = f > 0.66 ? vec3(0.99, 0.95, 0.95) : (f > 0.33 ? vec3(0.99, 0.84, 0.3) : vec3(0.97, 0.6, 0.75));
  vec3 head = vec3(0.0, 0.0, 6.0);
  if (length(m - head) < 1.1) return solid(vec3(0.95, 0.72, 0.2));
  for (int i = 0; i < 5; i++) {
    float a = float(i) * 1.2566 + ph;
    if (length(m - head - vec3(cos(a) * 2.2, sin(a) * 2.2, 0.3)) < 1.5) return solid(col);
  }
  if (m.z < 6.0 && length(m.xy) < 0.4) return solid(vec3(0.3, 0.55, 0.3));
  if (abs(m.z - 2.5 - m.x * 0.3) < 0.4 && ell2(m.xy - vec2(1.8, 0.0), vec2(1.9, 0.8))) return solid(vec3(0.35, 0.6, 0.32));
  return NONE;
}

vec4 mCactus(vec3 m, float ph) {
  float a = atan(m.y, m.x);
  vec3 dark = vec3(0.24, 0.46, 0.26), light = vec3(0.33, 0.58, 0.33);
  vec3 rib = step(0.5, 0.5 + 0.5 * cos(a * 8.0)) > 0.5 ? light : dark;
  if (length(m - vec3(0.0, 0.0, 16.4)) < 0.9) return solid(vec3(0.97, 0.55, 0.62));
  if (length(m - vec3(0.0, 0.0, 14.0)) < 2.4 || (m.z < 14.0 && length(m.xy) < 2.4)) return solid(rib);
  // Arms: out to the side, then up.
  if (sdSeg3(m, vec3(0.0, 1.5, 6.0), vec3(0.0, 5.0, 6.0)) < 1.3 || sdSeg3(m, vec3(0.0, 5.0, 6.0), vec3(0.0, 5.0, 10.5)) < 1.3) return solid(light);
  if (sdSeg3(m, vec3(0.0, -1.5, 8.0), vec3(0.0, -4.6, 8.0)) < 1.2 || sdSeg3(m, vec3(0.0, -4.6, 8.0), vec3(0.0, -4.6, 12.0)) < 1.2) return solid(dark);
  return NONE;
}

vec4 mYarn(vec3 m, float ph) {
  float pick = fract(ph * 0.29);
  vec3 col = pick > 0.66 ? vec3(0.93, 0.45, 0.55) : (pick > 0.33 ? vec3(0.30, 0.68, 0.70) : vec3(0.95, 0.73, 0.27));
  vec3 q = m - vec3(0.0, 0.0, 4.8);
  if (length(q) > 5.0) return NONE;
  vec3 n = normalize(q + 0.001);
  float wind = min(abs(sin(dot(n, vec3(0.8, 0.5, 0.3)) * 9.0)), abs(sin(dot(n, vec3(-0.3, 0.7, 0.6)) * 8.0)));
  return solid(wind < 0.25 ? col * 0.72 : col);
}

/** A model by sprite index, or a = -1 when it has no isometric model. */
vec4 mLighthouse(vec3 m, float ph, float night) {
  float r = length(m.xy);
  if (m.z <= 3.0) {
    float a = atan(m.y, m.x);
    if (r <= 7.0 + 1.1 * sin(a * 3.0 + 1.3) + 0.7 * sin(a * 5.0)) return solid(m.z > 2.2 ? vec3(0.62, 0.61, 0.58) : vec3(0.47, 0.46, 0.44));
    return NONE;
  }
  if (m.z <= 20.0 && r <= 3.3 - 0.045 * (m.z - 3.0)) return solid(fract((m.z - 3.0) / 4.4) < 0.5 ? vec3(0.86, 0.22, 0.2) : vec3(0.97, 0.96, 0.93));
  if (m.z > 20.0 && m.z <= 21.0 && r <= 4.0) return solid(vec3(0.2, 0.2, 0.24));
  if (m.z > 21.0 && m.z <= 23.6 && r <= 2.2) return solid(mix(vec3(0.98, 0.86, 0.45), vec3(1.0, 0.95, 0.6) / 0.6, night));
  if (m.z > 23.6 && m.z <= 26.0 && r <= 2.7 * (1.0 - (m.z - 23.6) / 2.4)) return solid(vec3(0.72, 0.18, 0.17));
  return NONE;
}

vec4 mVolcano(vec3 m, float ph, float night) {
  float a = atan(m.y, m.x);
  float r = length(m.xy);
  float slope = 14.0 * (1.0 - m.z / 14.5) + 0.8 * sin(a * 4.0 + 0.7);
  if (m.z > 14.0 || r > slope) return NONE;
  if (m.z > 10.5 && r < 2.6) return solid(mix(vec3(0.95, 0.42, 0.14), vec3(1.0, 0.55, 0.2) / 0.6, night));
  return solid(m.z > 9.0 ? vec3(0.42, 0.33, 0.29) : (m.z > 4.0 ? vec3(0.36, 0.29, 0.26) : vec3(0.29, 0.25, 0.24)));
}

vec4 mStone(vec3 m, float ph) {
  if (m.z > 2.0 || !ell2(m.xy, vec2(4.2, 3.2) * (1.0 - 0.25 * m.z / 2.0))) return NONE;
  return solid(m.z > 1.4 ? vec3(0.66, 0.65, 0.62) : vec3(0.52, 0.52, 0.5));
}

vec4 mFerry(vec3 m, float ph) {
  m.z -= sin(ph * 1.4) * 0.25;
  vec2 h = m.xy - vec2(-2.0, 0.0);
  bool hull = (abs(h.x) <= 10.0 && abs(h.y) <= 5.0) || ell2(m.xy - vec2(7.0, 0.0), vec2(7.0, 5.0));
  if (m.z <= 2.5 && hull) return solid(m.z > 1.8 ? vec3(0.95, 0.94, 0.9) : vec3(0.82, 0.24, 0.2));
  if (m.z > 2.5 && m.z <= 6.0 && abs(m.x + 1.0) <= 5.0 && abs(m.y) <= 3.2) return solid(m.z > 5.4 ? vec3(0.95, 0.94, 0.9) : vec3(0.36, 0.56, 0.76));
  if (m.z > 2.5 && m.z <= 9.0 && length(m.xy - vec2(-6.5, 0.0)) <= 1.4) return solid(m.z > 7.6 ? vec3(0.12) : vec3(0.97, 0.78, 0.25));
  return NONE;
}

vec4 mBottle(vec3 m, float ph) {
  m.z -= sin(ph * 2.0) * 0.3;
  float tilt = sin(ph * 1.5) * 0.25;
  vec2 q = vec2(m.x * cos(tilt) - m.y * sin(tilt), m.x * sin(tilt) + m.y * cos(tilt));
  if (m.z > 3.6) return NONE;
  if (q.x > 5.0 && q.x <= 7.8 && length(vec2(q.y, m.z - 1.6)) < 0.9) return solid(q.x > 7.0 ? vec3(0.6, 0.42, 0.25) : vec3(0.55, 0.78, 0.62));
  if (length(vec3(q / vec2(5.2, 2.1), (m.z - 1.6) / 1.7)) <= 1.0) {
    if (abs(q.y) < 0.9 && abs(q.x) < 2.6 && m.z > 2.6) return solid(vec3(0.96, 0.92, 0.8));
    return solid(vec3(0.52, 0.76, 0.6));
  }
  return NONE;
}

vec4 isoModel(int kind, vec3 m, float ph) {
  if (kind == 0) return mKayak(m, ph);
  if (kind == 1) return mKiteFlier(m, ph);
  if (kind == 2) return mDuck(m, ph);
  if (kind == 3) return mBirds(m, ph);
  if (kind == 4) return mSailboat(m, ph);
  if (kind == 5) return mDrift(m, ph, true);
  if (kind == 6) return mSeal(m, ph);
  if (kind == 7) return mKoi(m, ph);
  if (kind == 8) return mButterflies(m, ph);
  if (kind == 9) return mDrift(m, ph, false);
  if (kind == 10) return mTumbleweed(m, ph);
  if (kind == 11) return mTurtle(m, ph);
  if (kind == 12) return mCat(m, ph);
  if (kind == 16) return mRock(m, ph);
  if (kind == 17) return mLily(m, ph);
  if (kind == 18) return mIceberg(m, ph);
  if (kind == 19) return mCoral(m, ph);
  if (kind == 20) return mFlower(m, ph);
  if (kind == 21) return mCactus(m, ph);
  if (kind == 22) return mPalm(m, ph);
  if (kind == 23) return mReeds(m, ph);
  if (kind == 24) return mYarn(m, ph);
  if (kind == 25) return NONE; // paw prints are only marks on the ground
  if (kind == 26) return mLighthouse(m, ph, uNightness);
  if (kind == 27) return mVolcano(m, ph, uNightness);
  if (kind == 28) return mStone(m, ph);
  if (kind == 30) return mFerry(m, ph);
  if (kind == 31) return mBottle(m, ph);
  return vec4(0.0, 0.0, 0.0, -1.0);
}

/** On the ground under a model: wakes, foam rings, shade. */
vec4 isoGroundMark(int kind, vec2 m) {
  bool boat = kind == 0 || kind == 2 || kind == 4 || kind == 6 || kind == 30;
  if (boat && m.x < -8.0 && m.x > -34.0 && abs(m.y) < 1.2 + (-8.0 - m.x) * 0.12) return vec4(vec3(1.0), 0.3);
  if ((kind == 26 || kind == 27) && length(m) < (kind == 26 ? 10.0 : 17.0)) {
    float a = atan(m.y, m.x);
    float r = kind == 26 ? 7.0 + 1.1 * sin(a * 3.0 + 1.3) : 14.0 + 0.8 * sin(a * 4.0 + 0.7);
    if (length(m) < r + 2.0) return vec4(vec3(1.0), 0.45);
  }
  if (kind == 31 && abs(length(m) - 7.0 - sin(uPhase * 2.0) * 0.6) < 0.7) return vec4(vec3(1.0), 0.35);
  if ((kind == 16 || kind == 18) && length(m) < 13.0) {
    float a = atan(m.y, m.x);
    float r = kind == 16 ? 7.0 + 1.3 * sin(a * 3.0) : 11.0 + 2.0 * sin(a * 4.0);
    if (length(m) < r + 2.0) return vec4(vec3(1.0), 0.45);
  }
  if (kind == 22 && length(m - vec2(9.0, 3.0)) < 8.0) return vec4(vec3(0.0), 0.16);
  if (kind == 3) {
    for (int i = 0; i < 3; i++) if (ell2(m - birdAt(i, uPhase) - vec2(8.0, 8.0), vec2(3.0, 2.0))) return vec4(vec3(0.0), 0.12);
  }
  if (kind == 1 && ell2(m - vec2(-12.0, 0.0), vec2(5.0, 2.5))) return vec4(vec3(0.0), 0.12);
  if (kind == 9 || kind == 5) { // shadows on the treetops below
    for (int i = 0; i < 5; i++) if (length(m - driftAt(i, uPhase).xy) < 2.4) return vec4(vec3(0.0), 0.28);
  }
  if ((kind == 10 || kind == 24 || kind == 12 || kind == 21 || kind == 20) && ell2(m - vec2(1.5, 1.5), vec2(kind == 12 ? 8.0 : 5.0, kind == 12 ? 4.5 : 4.0)))
    return vec4(vec3(0.0), 0.2);
  if (kind == 25) {
    float d = 10.0;
    for (int i = 0; i < 4; i++) {
      vec2 q = m - vec2(-8.0 + float(i) * 5.5, (i % 2 == 0) ? 2.4 : -2.4);
      d = min(d, min(length(q / vec2(1.3, 1.5)) - 1.0, min(length(q - vec2(1.9, 0.0)) - 0.55, min(length(q - vec2(1.6, 1.25)), length(q - vec2(1.6, -1.25))) - 0.5)));
    }
    if (d <= 0.0) return vec4(vec3(0.25, 0.17, 0.12), 0.38);
  }
  return vec4(0.0);
}

vec2 rot(vec2 q, float a) {
  return vec2(q.x * cos(a) - q.y * sin(a), q.x * sin(a) + q.y * cos(a));
}

void main() {
  bool pixel = uCellPx >= 1.5;
  // Pixel art draws one fragment per cell, so sprites share the terrain's grid.
  vec2 px = vec2(gl_FragCoord.x * (pixel ? uCellPx : 1.0), uViewport.y - gl_FragCoord.y * (pixel ? uCellPx : 1.0));
  vec2 l = (px - uCenter) / uSpriteScale;
  float c0 = cos(-uHeading), s0 = sin(-uHeading);
  vec2 p = vec2(l.x * c0 - l.y * s0, l.x * s0 + l.y * c0);
  if (pixel) p /= 1.35;

  vec4 c = vec4(0.0);
  float ph = uPhase;
  if (uIso == 1 && isoModel(uKind, vec3(0.0, 0.0, 99.0), ph).a >= 0.0) {
    // Stacked slices: walk down from the model's top; the first solid one is seen.
    vec2 d = (px - uCenter) / uSpriteScale / uModelScale;
    float ch = cos(uHeading), sh = sin(uHeading);
    for (int k = 0; k < 80; k++) {
      float z = uZTop - float(k) * 0.5;
      if (z < 0.0) break;
      vec2 g = d + vec2(0.0, z);
      vec2 wl = vec2(g.y + g.x * 0.5, g.y - g.x * 0.5);
      vec2 m = vec2(wl.x * ch + wl.y * sh, -wl.x * sh + wl.y * ch);
      vec4 hit = isoModel(uKind, vec3(m, z), ph);
      if (hit.a <= 0.0) continue;
      bool cap = isoModel(uKind, vec3(m, z + 0.75), ph).a <= 0.0;
      float side = clamp((wl.y - wl.x) / (length(wl) + 0.001), -1.0, 1.0);
      float shade = cap ? 1.08 : 0.8 + 0.14 * side;
      c = vec4(hit.rgb * shade * (0.85 + 0.15 * z / max(uZTop, 1.0)), 1.0);
      break;
    }
    if (c.a == 0.0) {
      vec2 g = d;
      vec2 wl = vec2(g.y + g.x * 0.5, g.y - g.x * 0.5);
      vec4 mark = isoGroundMark(uKind, vec2(wl.x * ch + wl.y * sh, -wl.x * sh + wl.y * ch));
      c = vec4(mark.rgb, pixel ? step(0.01, mark.a) * mark.a : mark.a);
    }
  } else if (uKind == 0) { // kayak
    float wake = sdSegment(p, vec2(-14.0, 0.0), vec2(-34.0, 0.0)) - 1.6 - (p.x < -14.0 ? (-14.0 - p.x) * 0.12 : 0.0);
    c = over(c, vec3(1.0), wake, pixel);
    c.a *= 0.3;
    c = over(c, vec3(0.95, 0.38, 0.2), sdEllipse(p, vec2(13.0, 3.4)), pixel);
    c = over(c, vec3(0.14, 0.18, 0.28), length(p) - 2.6, pixel);
    float a = sin(ph * 3.2) * 0.9;
    vec2 dir = vec2(sin(a), cos(a)) * 8.5;
    c = over(c, vec3(0.98, 0.86, 0.38), sdSegment(p, -dir, dir) - 0.9, pixel);
  } else if (uKind == 1) { // kite flier
    vec2 kite = vec2(-30.0, -18.0) + vec2(sin(ph * 0.9), cos(ph * 1.3)) * 3.0;
    c = over(c, vec3(0.15), sdSegment(p, vec2(0.0), kite) - (pixel ? 0.6 : 0.35), pixel);
    vec2 qq = p - kite;
    float d = (abs(qq.x) / 6.0 + abs(qq.y) / 9.0 - 1.0) * 5.0;
    c = over(c, qq.y < 0.0 ? vec3(0.95, 0.3, 0.35) : vec3(0.98, 0.8, 0.25), d, pixel);
    c = over(c, vec3(0.9, 0.3, 0.35), sdSegment(p, kite + vec2(0.0, 9.0), kite + vec2(sin(ph * 2.0) * 3.0, 18.0)) - 0.7, pixel);
    c = over(c, vec3(0.2, 0.25, 0.4), length(p) - 3.2, pixel);
    c = over(c, vec3(0.95, 0.8, 0.65), length(p - vec2(0.5, 0.0)) - 1.6, pixel);
  } else if (uKind == 2) { // duck
    float bob = sin(ph * 2.0) * 0.3;
    c = over(c, vec3(1.0), sdSegment(p, vec2(-8.0, 0.0), vec2(-20.0, 0.0)) - 1.2, pixel);
    c.a *= 0.4;
    c = over(c, vec3(0.55, 0.42, 0.3), sdEllipse(p + vec2(0.0, bob), vec2(7.0, 4.5)), pixel);
    c = over(c, vec3(0.15, 0.45, 0.25), length(p - vec2(5.5, bob)) - 2.6, pixel);
    c = over(c, vec3(0.95, 0.65, 0.2), sdEllipse(p - vec2(8.5, bob), vec2(1.6, 0.9)), pixel);
  } else if (uKind == 3) { // birds
    for (int i = 0; i < 3; i++) {
      float fi = float(i);
      vec2 o = vec2(-fi * 9.0, (i == 1 ? 7.0 : (i == 2 ? -7.0 : 0.0)));
      float flap = (pixel ? sign(sin(ph * 7.0 + fi)) : sin(ph * 7.0 + fi)) * 3.0;
      vec2 qq = p - o;
      float d = min(sdSegment(qq, vec2(0.0), vec2(-3.0, 5.0 + flap)), sdSegment(qq, vec2(0.0), vec2(-3.0, -5.0 - flap)));
      c = over(c, vec3(0.15, 0.18, 0.25), d - 0.8, pixel);
    }
  } else if (uKind == 4) { // sailboat
    c = over(c, vec3(1.0), sdSegment(p, vec2(-10.0, 0.0), vec2(-30.0, 0.0)) - 1.5, pixel);
    c.a *= 0.3;
    c = over(c, vec3(0.55, 0.32, 0.2), sdEllipse(p, vec2(11.0, 3.6)), pixel);
    float sway = sin(ph * 0.8) * 0.15;
    vec2 qq = vec2(p.x, p.y - sway * p.x);
    float sail = max(max(-qq.y, qq.x - 7.0 + qq.y * 0.6), -(qq.x + 6.0));
    c = over(c, vec3(0.98, 0.97, 0.93), max(sail, qq.y - 11.0), pixel);
  } else if (uKind == 6) { // seal
    c = over(c, vec3(1.0), sdSegment(p, vec2(-9.0, 0.0), vec2(-20.0, 0.0)) - 1.0, pixel);
    c.a *= 0.3;
    float bob = sin(ph * 1.6) * 0.4;
    c = over(c, vec3(0.42, 0.44, 0.48), sdEllipse(p + vec2(0.0, bob), vec2(9.5, 4.4)), pixel);
    c = over(c, vec3(0.36, 0.38, 0.42), sdEllipse(p - vec2(-2.0, 4.6 + bob), vec2(3.0, 1.2)), pixel);
    c = over(c, vec3(0.36, 0.38, 0.42), sdEllipse(p - vec2(-2.0, -4.6 + bob), vec2(3.0, 1.2)), pixel);
    c = over(c, vec3(0.5, 0.52, 0.56), length(p - vec2(8.5, bob)) - 3.3, pixel);
    c = over(c, vec3(0.08, 0.08, 0.1), length(p - vec2(10.5, bob + 1.2)) - 0.6, pixel);
  } else if (uKind == 7) { // koi
    float swish = sin(ph * 6.0) * 2.5;
    vec2 tail = p - vec2(-9.0, swish * 0.6);
    c = over(c, vec3(0.97, 0.45, 0.18), max(abs(tail.y) - (tail.x + 4.0) * 0.8, max(tail.x, -tail.x - 4.0)), pixel);
    c = over(c, vec3(0.97, 0.52, 0.2), sdEllipse(p - vec2(0.0, swish * 0.15), vec2(8.0, 2.8)), pixel);
    c = over(c, vec3(0.99, 0.97, 0.93), length(p - vec2(1.5, 0.6)) - 1.5, pixel);
    c = over(c, vec3(0.99, 0.97, 0.93), length(p - vec2(-3.5, -0.8)) - 1.1, pixel);
  } else if (uKind == 8) { // butterflies
    for (int i = 0; i < 2; i++) {
      float fi = float(i);
      vec2 o = vec2(fi * -12.0, fi * 7.0) + vec2(sin(ph * 2.0 + fi) * 2.0, cos(ph * 1.7) * 2.0);
      vec2 qq = p - o;
      float flap = 0.35 + 0.65 * abs(sin(ph * 9.0 + fi * 1.3));
      if (pixel) flap = flap > 0.6 ? 1.0 : 0.4;
      vec3 wing = i == 0 ? vec3(0.99, 0.82, 0.25) : vec3(0.45, 0.7, 0.98);
      c = over(c, wing, sdEllipse(qq - vec2(0.0, 3.2 * flap), vec2(2.8, 3.0 * flap)), pixel);
      c = over(c, wing, sdEllipse(qq + vec2(0.0, 3.2 * flap), vec2(2.8, 3.0 * flap)), pixel);
      c = over(c, vec3(0.15, 0.12, 0.1), sdEllipse(qq, vec2(2.6, 0.7)), pixel);
    }
  } else if (uKind == 9) { // leaves
    for (int i = 0; i < 4; i++) {
      float fi = float(i);
      vec2 o = vec2(sin(ph * 0.6 + fi * 2.4) * 14.0, cos(ph * 0.45 + fi * 1.7) * 12.0);
      vec2 qq = rot(p - o, ph * (0.8 + fi * 0.35));
      vec3 col = fi < 1.0 ? vec3(0.93, 0.52, 0.16) : (fi < 2.0 ? vec3(0.82, 0.25, 0.12) : (fi < 3.0 ? vec3(0.96, 0.76, 0.26) : vec3(0.7, 0.36, 0.14)));
      c = over(c, col, sdEllipse(qq, vec2(3.2, 1.7)), pixel);
    }
  } else if (uKind == 10) { // tumbleweed
    vec2 qq = rot(p, ph * 3.0);
    float ring = abs(length(qq) - 5.0) - 0.8;
    float spokes = min(abs(qq.y) - 0.5, abs(qq.x * 0.7 + qq.y * 0.7) - 0.5);
    c = over(c, vec3(0.0), sdEllipse(p - vec2(-1.0, 4.0), vec2(6.0, 2.0)), pixel);
    c.a *= 0.25;
    c = over(c, vec3(0.62, 0.45, 0.25), max(min(ring, spokes), length(qq) - 6.2), pixel);
  } else if (uKind == 11) { // turtle
    float paddle = sin(ph * 2.4) * 1.5;
    vec3 skin = vec3(0.45, 0.6, 0.38);
    c = over(c, skin, sdEllipse(p - vec2(4.0 + paddle * 0.3, 6.0), vec2(3.0, 1.4)), pixel);
    c = over(c, skin, sdEllipse(p - vec2(4.0 + paddle * 0.3, -6.0), vec2(3.0, 1.4)), pixel);
    c = over(c, skin, sdEllipse(p - vec2(-5.0 - paddle * 0.3, 4.5), vec2(2.0, 1.1)), pixel);
    c = over(c, skin, sdEllipse(p - vec2(-5.0 - paddle * 0.3, -4.5), vec2(2.0, 1.1)), pixel);
    c = over(c, skin, length(p - vec2(8.0, 0.0)) - 2.4, pixel);
    c = over(c, vec3(0.28, 0.42, 0.24), sdEllipse(p, vec2(7.0, 5.8)), pixel);
    c = over(c, vec3(0.36, 0.52, 0.3), sdEllipse(p, vec2(4.0, 3.2)), pixel);
  } else if (uKind == 12) { // cat, from above: tabby padding along, tail swishing
    p /= 1.3;
    float tailW = pixel ? 1.7 : 1.3;
    float eyeY = pixel ? 2.0 : 1.3;
    float eyeR = pixel ? 0.9 : 0.7;
    vec3 fur = vec3(0.91, 0.58, 0.29);
    vec3 stripe = vec3(0.74, 0.40, 0.17);
    vec3 paw = vec3(0.98, 0.94, 0.88);
    float gait = pixel ? sign(sin(ph * 8.0)) : sin(ph * 8.0);
    float swish = sin(ph * 2.2) * 3.5;
    c = over(c, vec3(0.0), sdEllipse(p - vec2(-0.5, 1.8), vec2(9.0, 5.0)), pixel);
    c.a *= 0.22;
    vec2 t0 = vec2(-6.5, 0.0), t1 = vec2(-12.0, swish * 0.5), t2 = vec2(-16.0, swish * 1.4);
    float tail = min(sdSegment(p, t0, t1), sdSegment(p, t1, t2)) - tailW;
    c = over(c, fur, tail, pixel);
    c = over(c, stripe, max(tail, -(length(p - t2) - 2.2)), pixel);
    c = over(c, paw, length(p - vec2(4.5 + gait * 1.3, 4.3)) - 1.4, pixel);
    c = over(c, paw, length(p - vec2(-4.0 - gait * 1.3, 4.3)) - 1.4, pixel);
    c = over(c, paw, length(p - vec2(4.5 - gait * 1.3, -4.3)) - 1.4, pixel);
    c = over(c, paw, length(p - vec2(-4.0 + gait * 1.3, -4.3)) - 1.4, pixel);
    float body = sdEllipse(p, vec2(7.5, 4.3));
    c = over(c, fur, body, pixel);
    float band = sin(p.x * 1.5 + 1.0);
    c = over(c, stripe, max(body + 0.8, pixel ? (band > 0.45 ? -1.0 : 1.0) : (0.45 - band) * 3.0), pixel);
    vec2 hd = vec2(8.8, sin(ph * 4.0) * 0.25);
    c = over(c, fur, min(sdSegment(p, hd + vec2(0.6, 2.0), hd + vec2(2.6, 3.9)), sdSegment(p, hd + vec2(0.6, -2.0), hd + vec2(2.6, -3.9))) - 1.1, pixel);
    c = over(c, fur, length(p - hd) - 3.6, pixel);
    c = over(c, stripe, sdSegment(p, hd + vec2(-2.2, 0.0), hd + vec2(0.2, 0.0)) - 0.6, pixel);
    // Eyes catch the light at night: brighter, so the global dimming leaves them glowing.
    float glow = smoothstep(0.35, 0.85, uNightness);
    vec3 eye = mix(vec3(0.2, 0.25, 0.12), vec3(0.8, 1.0, 0.45) / (1.0 - 0.4 * uNightness), glow);
    c = over(c, eye, length(p - hd - vec2(1.8, eyeY)) - eyeR, pixel);
    c = over(c, eye, length(p - hd - vec2(1.8, -eyeY)) - eyeR, pixel);
    if (!pixel) c = over(c, vec3(0.93, 0.55, 0.6), length(p - hd - vec2(3.4, 0.0)) - 0.5, pixel);
  } else if (uKind == 16) { // rock
    float a = atan(p.y, p.x);
    float r = 7.0 + 1.3 * sin(a * 3.0 + ph) + 0.8 * sin(a * 5.0 + ph * 2.0);
    c = over(c, vec3(0.0), length(p - vec2(1.5, 1.5)) - r, pixel);
    c.a *= 0.25;
    c = over(c, vec3(0.5, 0.5, 0.48), length(p) - r, pixel);
    c = over(c, vec3(0.64, 0.63, 0.6), length(p + vec2(1.8, 1.8)) - r * 0.55, pixel);
  } else if (uKind == 17) { // lily pad
    float a = atan(p.y, p.x);
    float notch = step(abs(a - 0.4), 0.28);
    c = over(c, vec3(0.3, 0.55, 0.3), notch > 0.5 ? 1.0 : length(p) - 7.0, pixel);
    c = over(c, vec3(0.36, 0.63, 0.34), notch > 0.5 ? 1.0 : length(p) - 4.5, pixel);
    if (fract(ph * 0.37) > 0.5) {
      c = over(c, vec3(0.98, 0.72, 0.84), length(p + vec2(1.5, 1.0)) - 2.2, pixel);
      c = over(c, vec3(0.99, 0.9, 0.5), length(p + vec2(1.5, 1.0)) - 0.8, pixel);
    }
  } else if (uKind == 18) { // iceberg
    float a = atan(p.y, p.x);
    float r = 11.0 + 2.0 * sin(a * 4.0 + ph) + 1.2 * sin(a * 7.0 + ph * 3.0);
    c = over(c, vec3(0.55, 0.8, 0.92), length(p) - r - 3.0, pixel);
    c.a *= 0.4;
    c = over(c, vec3(0.88, 0.95, 0.99), length(p) - r, pixel);
    c = over(c, vec3(0.98, 1.0, 1.0), length(p + vec2(2.0, 2.5)) - r * 0.55, pixel);
  } else if (uKind == 19) { // coral
    for (int i = 0; i < 5; i++) {
      float fi = float(i);
      vec2 o = vec2(cos(fi * 1.3 + ph) * 4.5, sin(fi * 2.1 + ph) * 4.5);
      vec3 col = fract(ph * 0.21 + fi * 0.37) > 0.5 ? vec3(0.98, 0.5, 0.45) : vec3(0.98, 0.7, 0.35);
      c = over(c, col, length(p - o) - (3.2 - fi * 0.3), pixel);
    }
  } else if (uKind == 20) { // flower
    float f = fract(ph * 0.31);
    vec3 col = f > 0.66 ? vec3(0.99, 0.95, 0.95) : (f > 0.33 ? vec3(0.99, 0.84, 0.3) : vec3(0.97, 0.6, 0.75));
    // Small cells: four petals placed cell by cell around a dark heart, lit from the upper left.
    vec2 o = (px - uCenter) / uCellPx;
    vec2 k = floor(abs(o));
    bool small = pixel && uCellPx <= 4.0 * uSpriteScale;
    if (small && k.x + k.y < 1.5) c = vec4(k.x + k.y < 0.5 ? vec3(0.86, 0.5, 0.14) : col * (o.x + o.y > 0.0 ? 0.84 : 1.0), 1.0);
    for (int i = 0; i < 5 && !small; i++) {
      float a = float(i) * 1.2566 + ph;
      c = over(c, col, length(p - vec2(cos(a), sin(a)) * 2.8) - 2.0, pixel);
    }
    if (!small) c = over(c, vec3(0.95, 0.72, 0.2), length(p) - 1.3, pixel);
  } else if (uKind == 21) { // cactus
    float a = atan(p.y, p.x);
    float rib = 0.5 + 0.5 * cos(a * 8.0);
    c = over(c, vec3(0.0), length(p - vec2(2.0, 2.0)) - 7.0, pixel);
    c.a *= 0.25;
    c = over(c, mix(vec3(0.24, 0.46, 0.26), vec3(0.33, 0.58, 0.33), pixel ? step(0.5, rib) : rib), length(p) - 6.5, pixel);
    c = over(c, vec3(0.97, 0.55, 0.62), length(p) - 1.6, pixel);
  } else if (uKind == 22) { // palm
    float sway = sin(ph * 1.1) * 0.12;
    for (int i = 0; i < 6; i++) {
      float a = float(i) * 1.047 + sway;
      vec2 dir = vec2(cos(a), sin(a));
      vec2 qq = vec2(dot(p, dir), dot(p, vec2(-dir.y, dir.x)));
      c = over(c, vec3(0.2, 0.5, 0.25), sdEllipse(qq - vec2(7.0, 0.0), vec2(7.0, 2.0)), pixel);
    }
    c = over(c, vec3(0.5, 0.36, 0.2), length(p) - 2.2, pixel);
  } else if (uKind == 23) { // reeds
    for (int i = 0; i < 4; i++) {
      float fi = float(i);
      float sway = sin(ph * 1.3 + fi) * 1.2;
      vec2 base = vec2(-4.5 + fi * 3.0, 6.0);
      vec2 top = base + vec2(sway, -11.0 + fi * 1.5);
      c = over(c, vec3(0.35, 0.52, 0.28), sdSegment(p, base, top) - 0.6, pixel);
      c = over(c, vec3(0.45, 0.3, 0.18), sdEllipse(p - top, vec2(1.0, 2.2)), pixel);
    }
  } else if (uKind == 24) { // ball of yarn with a loose thread
    float pick = fract(ph * 0.29);
    vec3 col = pick > 0.66 ? vec3(0.93, 0.45, 0.55) : (pick > 0.33 ? vec3(0.30, 0.68, 0.70) : vec3(0.95, 0.73, 0.27));
    vec3 dark = col * 0.72;
    float strand = sdSegment(p, vec2(3.5, 2.5), vec2(8.0, 4.0 + sin(p.x * 0.9) * 1.2)) - 0.5;
    c = over(c, col, strand, pixel);
    c = over(c, vec3(0.0), length(p - vec2(1.2, 1.4)) - 5.2, pixel);
    c.a *= 0.25;
    c = over(c, col, length(p) - 5.0, pixel);
    float strands = min(abs(length(p - vec2(-3.0, -1.0)) - 4.2), abs(length(p - vec2(2.5, -3.0)) - 4.6)) - 0.45;
    c = over(c, dark, max(strands, length(p) - 4.4), pixel);
  } else if (uKind == 25) { // a trail of paw prints
    vec3 ink = vec3(0.25, 0.17, 0.12);
    float d = 10.0;
    for (int i = 0; i < 4; i++) {
      float fi = float(i);
      vec2 o = vec2(-8.0 + fi * 5.5, (i % 2 == 0) ? 2.4 : -2.4);
      vec2 qq = p - o;
      d = min(d, sdEllipse(qq, vec2(1.3, 1.5)));
      d = min(d, length(qq - vec2(1.9, 0.0)) - 0.55);
      d = min(d, length(qq - vec2(1.6, 1.25)) - 0.5);
      d = min(d, length(qq - vec2(1.6, -1.25)) - 0.5);
    }
    c = over(c, ink, d, pixel);
    c.a *= 0.38;
  } else if (uKind == 26) { // lighthouse on a rock, seen from the side; at night two beams sweep the water
    float night = smoothstep(0.15, 0.6, uNightness);
    float glowDiv = 1.0 / (1.0 - 0.4 * uNightness);
    if (night > 0.0 && uIso == 0) {
      float water = smoothstep(4.0, 14.0, coastAt(px));
      vec2 b = p - vec2(0.0, -20.0);
      float a = ph * 0.7;
      float beam = 0.0;
      for (int k = 0; k < 2; k++) {
        vec2 d = vec2(cos(a + float(k) * 3.14159), sin(a + float(k) * 3.14159));
        float t = dot(b, d), side = abs(dot(b, vec2(-d.y, d.x)));
        float cone = 1.0 - smoothstep(t * 0.1, t * 0.17 + 0.5, side);
        beam = max(beam, step(3.0, t) * cone * (1.0 - smoothstep(30.0, 92.0, t)));
      }
      if (pixel) beam = step(0.5, beam) * 0.6;
      c = vec4(vec3(1.0, 0.94, 0.7) * glowDiv, 0.36 * beam * water * night);
    }
    c = overA(c, vec3(1.0), abs(sdEllipse(p - vec2(0.0, 2.0), vec2(11.5, 4.8))) - 0.7 - 0.3 * sin(ph * 1.7), pixel, 0.45);
    c = overA(c, vec3(0.0), sdSegment(p, vec2(1.0, 1.0), vec2(10.0, 6.0)) - 2.2, pixel, 0.2);
    float rock = sdEllipse(p - vec2(0.0, 1.0), vec2(9.0, 4.0)) - 0.6 * sin(p.x * 1.3 + 1.0);
    c = over(c, vec3(0.44, 0.44, 0.42), rock, pixel);
    c = over(c, vec3(0.6, 0.59, 0.56), sdEllipse(p - vec2(-1.5, -0.2), vec2(5.5, 2.2)), pixel);
    float k = clamp(-p.y / 17.0, 0.0, 1.0);
    float tower = max(abs(p.y + 8.5) - 8.5, abs(p.x) - mix(3.4, 2.4, k));
    vec3 band = fract(-p.y / 5.5) < 0.5 ? vec3(0.86, 0.22, 0.2) : vec3(0.97, 0.96, 0.93);
    c = over(c, band * (p.x > 1.0 ? 0.84 : 1.0), tower, pixel);
    c = over(c, vec3(0.2, 0.2, 0.24), max(abs(p.y + 17.8) - (pixel ? 1.1 : 0.8), abs(p.x) - 3.4), pixel);
    c = over(c, mix(vec3(0.98, 0.86, 0.45), vec3(1.0, 0.95, 0.6) * glowDiv, night), max(abs(p.y + 20.0) - 1.4, abs(p.x) - 1.9), pixel);
    float roof = max(max(p.y + 21.4, -(p.y + 24.6)), abs(p.x) - 2.7 * (pixel ? 1.0 : clamp((p.y + 24.6) / 3.2, 0.0, 1.0)));
    c = over(c, vec3(0.72, 0.18, 0.17), roof, pixel);
  } else if (uKind == 27) { // volcanic islet seen from the side, smoke drifting from the crater
    float night = smoothstep(0.15, 0.6, uNightness);
    float glowDiv = 1.0 / (1.0 - 0.4 * uNightness);
    vec3 lava = mix(vec3(0.95, 0.42, 0.14), vec3(1.0, 0.55, 0.2) * glowDiv, night);
    c = overA(c, vec3(1.0), abs(sdEllipse(p - vec2(0.0, 3.0), vec2(17.5, 6.6))) - 0.8 - 0.4 * sin(ph * 1.3), pixel, 0.45);
    c = over(c, vec3(0.27, 0.23, 0.22), sdEllipse(p - vec2(0.0, 3.0), vec2(15.5, 5.6)), pixel);
    float k = clamp((3.0 - p.y) / 14.0, 0.0, 1.0);
    float hw = mix(15.0, 4.6, k) + 0.6 * sin(p.y * 1.1 + 0.5);
    float cone = max(abs(p.x) - hw, max(p.y - 3.0, -11.0 - p.y));
    vec3 rockCol = p.y > -2.0 ? vec3(0.33, 0.27, 0.25) : vec3(0.42, 0.33, 0.29);
    c = over(c, rockCol * (p.x > 2.0 ? 0.82 : 1.0), cone, pixel);
    c = over(c, lava, sdSegment(p, vec2(0.8, -10.5), vec2(2.6 + sin(p.y) * 0.5, -3.0)) - (pixel ? 0.9 : 0.6), pixel);
    c = over(c, vec3(0.15, 0.1, 0.09), sdEllipse(p - vec2(0.0, -11.0), vec2(4.6, 1.6)), pixel);
    c = over(c, lava, sdEllipse(p - vec2(0.0, -11.0), vec2(3.0, 0.9)), pixel);
    for (int i = 0; i < 3; i++) {
      float age = fract(ph * 0.12 + float(i) / 3.0);
      vec2 o = vec2(0.0, -13.0) + vec2(5.0, -9.0) * age * 1.6 + vec2(sin(ph * 0.8 + float(i) * 2.0) * 1.5, 0.0);
      float d = length(p - o) - (2.0 + 4.0 * age);
      float m = (pixel ? step(d, 0.0) : 1.0 - smoothstep(-0.8, 0.8, d)) * (1.0 - age) * 0.55;
      c = vec4(mix(c.rgb, vec3(0.86, 0.86, 0.85), m), max(c.a, m));
    }
  } else if (uKind == 28) { // a stepping stone
    float wob = 0.4 * sin(atan(p.y, p.x) * 3.0 + ph);
    c = over(c, vec3(1.0), abs(sdEllipse(p, vec2(5.4, 4.4)) - wob) - 0.5, pixel);
    c.a *= 0.35;
    c = over(c, vec3(0.0), sdEllipse(p - vec2(1.0, 1.0), vec2(4.2, 3.2)) - wob, pixel);
    c.a = min(c.a, 0.3);
    c = over(c, vec3(0.53, 0.53, 0.5), sdEllipse(p, vec2(4.2, 3.2)) - wob, pixel);
    c = over(c, vec3(0.66, 0.65, 0.62), sdEllipse(p + vec2(1.0, 0.9), vec2(2.2, 1.6)), pixel);
  } else if (uKind == 29) { // one span of a rope bridge, planks across
    c = over(c, vec3(0.0), sdBox2(p - vec2(1.5, 2.5), vec2(13.0, 4.6)), pixel);
    c.a *= 0.22;
    float deck = sdBox2(p, vec2(13.0, 4.6));
    // Pixel art gets wider planks, so the gaps survive the grid.
    float period = pixel ? 4.5 : 3.0;
    float plank = fract((p.x + 13.0) / period);
    float tone = hash21(vec2(floor((p.x + 13.0) / period) + ph * 9.0, 3.0));
    vec3 wood = mix(vec3(0.56, 0.4, 0.24), vec3(0.68, 0.5, 0.3), tone);
    c = over(c, plank < (pixel ? 0.7 : 0.8) ? wood : vec3(0.36, 0.25, 0.15), deck, pixel);
    float rope = min(abs(p.y - 5.3), abs(p.y + 5.3)) - (pixel ? 0.7 : 0.45);
    c = over(c, vec3(0.86, 0.76, 0.56), max(rope, abs(p.x) - 13.0), pixel);
    c = over(c, vec3(0.3, 0.21, 0.13), min(length(p - vec2(0.0, 5.3)), length(p + vec2(0.0, 5.3))) - 1.1, pixel);
  } else if (uKind == 30) { // ferry with its wake
    c = over(c, vec3(1.0), sdSegment(p, vec2(-12.0, 0.0), vec2(-40.0, 0.0)) - 2.0 - (p.x < -12.0 ? (-12.0 - p.x) * 0.14 : 0.0), pixel);
    c.a *= 0.3;
    float hull = min(sdBox2(p - vec2(-2.0, 0.0), vec2(10.0, 5.0)), sdEllipse(p - vec2(7.0, 0.0), vec2(7.0, 5.0)));
    c = over(c, vec3(0.82, 0.24, 0.2), hull, pixel);
    c = over(c, vec3(0.95, 0.94, 0.9), hull + 1.2, pixel);
    c = over(c, vec3(0.36, 0.56, 0.76), sdBox2(p - vec2(-1.0, 0.0), vec2(5.0, 3.2)), pixel);
    c = over(c, vec3(0.95, 0.94, 0.9), sdBox2(p - vec2(-1.0, 0.0), vec2(4.0, 2.2)), pixel);
    c = over(c, vec3(0.97, 0.78, 0.25), length(p - vec2(-6.5, 0.0)) - 1.5, pixel);
    c = over(c, vec3(0.12), length(p - vec2(-6.5, 0.0)) - 0.7, pixel);
  } else if (uKind == 31) { // a bottle with a message, rocking
    c = overA(c, vec3(1.0), abs(length(p) - 10.5 - sin(ph * 2.0) * 0.8) - 0.7, pixel, 0.35);
    float tilt = sin(ph * 1.5) * 0.25;
    vec2 q = vec2(p.x * cos(tilt) - p.y * sin(tilt), p.x * sin(tilt) + p.y * cos(tilt));
    c = overA(c, vec3(0.0), sdEllipse(q - vec2(1.0, 1.6), vec2(7.5, 3.0)), pixel, 0.18);
    c = over(c, vec3(0.6, 0.42, 0.25), sdSegment(q, vec2(10.6, 0.0), vec2(12.2, 0.0)) - 1.3, pixel);
    c = over(c, vec3(0.46, 0.7, 0.54), sdSegment(q, vec2(6.0, 0.0), vec2(10.6, 0.0)) - 1.2, pixel);
    c = over(c, vec3(0.52, 0.76, 0.6), sdEllipse(q, vec2(7.5, 3.0)), pixel);
    c = over(c, vec3(0.96, 0.92, 0.8), sdEllipse(q - vec2(-0.4, 0.0), vec2(4.2, 1.3)), pixel);
    if (!pixel) c = over(c, vec3(0.86, 0.96, 0.9), sdEllipse(q - vec2(-1.4, -1.6), vec2(3.8, 0.45)), pixel);
  } else if (uKind == 32) { // steam over land that has just surfaced
    float cov = 0.0;
    for (int i = 0; i < 4; i++) {
      float fi = float(i);
      if (ph < fi * 0.25) continue;
      float k = clamp((ph - fi * 0.25) / 2.0, 0.0, 1.0);
      vec2 o = vec2(sin(fi * 2.1) * 7.0 + sin(ph * 2.0 + fi) * 2.0, -2.0 - k * 22.0);
      float d = length(p - o) - (3.0 + k * 7.0);
      cov = max(cov, (pixel ? step(d, 0.0) : 1.0 - smoothstep(-1.0, 1.0, d)) * (1.0 - k) * 0.65);
    }
    c = vec4(vec3(0.96, 0.97, 0.98), cov);
  } else { // petals
    for (int i = 0; i < 5; i++) {
      float fi = float(i);
      vec2 o = vec2(sin(ph * 0.7 + fi * 2.1) * 14.0, cos(ph * 0.5 + fi * 1.3) * 12.0);
      vec2 qq = rot(p - o, ph * (1.0 + fi * 0.3));
      c = over(c, vec3(0.98, 0.75, 0.84), sdEllipse(qq, vec2(2.6, 1.5)), pixel);
    }
  }
  float light = 1.0 - 0.4 * uNightness;
  outColor = vec4(c.rgb * light * c.a * uAlpha, c.a * uAlpha);
}
`;

/** Crossfade between themes; in pixel art, cells flip over in dithered order. */
export const PRESENT_FRAG = /* glsl */ `${COMMON}
uniform sampler2D uCurrent;
uniform sampler2D uPrevious;
uniform float uFade;
uniform float uCellPx;     // pixels per texel of uCurrent; 1 when smooth
uniform float uPreviousPx; // pixels per texel of uPrevious
uniform vec2 uSize;
out vec4 outColor;

vec4 texel(sampler2D tex, float size) {
  ivec2 n = textureSize(tex, 0);
  ivec2 c = ivec2(vec2(gl_FragCoord.x, uSize.y - gl_FragCoord.y) / size);
  return texelFetch(tex, clamp(ivec2(c.x, n.y - 1 - c.y), ivec2(0), n - 1), 0);
}

void main() {
  vec4 a = texel(uCurrent, uCellPx);
  if (uFade >= 1.0) { outColor = a; return; }
  vec4 b = texel(uPrevious, uPreviousPx);
  if (uCellPx >= 1.5) {
    vec2 cell = floor(vec2(gl_FragCoord.x, uSize.y - gl_FragCoord.y) / (uCellPx * 2.0));
    outColor = uFade > bayer4(cell) ? a : b;
    return;
  }
  outColor = mix(b, a, uFade);
}
`;
