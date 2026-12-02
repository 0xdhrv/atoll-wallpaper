// GLSL ES 3.00 port of Atoll/Render/Shaders/Terrain.msl. Pixel coordinates are
// y-down like Metal's; each fragment shader flips gl_FragCoord with uSize.y.
// The coast field is stored packed in RGBA8 (24-bit fixed point), so the bake
// needs no float render-target extension.

export const MAX_SHAPES = 96;
export const MAX_RIPPLES = 16;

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
uniform vec2 uSize;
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
  vec2 p = vec2(gl_FragCoord.x, uSize.y - gl_FragCoord.y);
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
uniform vec2 uSize;
uniform int uAnimate;
uniform float uPixelCell;
uniform int uRippleCount;
uniform vec4 uRippleA[${MAX_RIPPLES}]; // center.xy, age, sign
uniform vec4 uRippleB[${MAX_RIPPLES}]; // base, speed, life, strength
uniform float uNightness;
uniform float uGolden;
uniform vec2 uCursor;
uniform float uCursorActive;
out vec4 outColor;

struct Shade {
  float s;
  vec2 pt;
  float t;
  float dither;
  bool pixel;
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
  ivec2 c = ivec2(clamp(vec2(px.x, uSize.y - px.y), vec2(0.0), vec2(sz - 1)));
  vec4 v = texelFetch(uDetail, c, 0);
  vec3 b = floor(v.rgb * 255.0 + 0.5);
  float x = b.r * 65536.0 + b.g * 256.0 + b.b;
  return x / 16777215.0 * 4096.0 - 2048.0;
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
    return mix(uPlate, uEdge, qz(smoothstep(uBandPlate, 0.0, s), 2.0, sh));
  }
  float k = smoothstep(uBandLine, near, s);
  vec3 c = mix(uNear, uFar, qz(k, 4.0, sh));

  if (uStyle == 1) {
    float spacing = mix(14.0, 7.0, k);
    float l = 1.0 - smoothstep(0.0, 0.9, abs(fract((pt.x + pt.y * 0.6) / spacing) - 0.5) * spacing);
    c = mix(c, uShadow, (sh.pixel ? step(0.5, l) : l) * (0.18 + 0.25 * k));
    c = mix(c, uLine, edgeMask(s, 2.0, 1.2, sh));
    return c;
  }

  if (s < near + 20.0) {
    float phase = (s + t * 7.0 + 4.0 * snoise(pt / 90.0)) / 16.0;
    float crest = fract(phase);
    float width = sh.pixel ? 0.12 : 0.08;
    float wave = step(crest, width) * (1.0 - smoothstep(near * 0.5, near + 20.0, s)) * step(uBandLine + 3.0, s);
    c = mix(c, uLine, wave * 0.35);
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
    float cellSize = sh.pixel ? max(uPixelCell, 2.0) : 18.0;
    vec2 cell = floor(pt / (cellSize * (sh.pixel ? 4.0 : 1.0)));
    float h = hash21(cell + floor(uSeedOffset));
    float blink = step(0.55, fract(t * (0.25 + h * 0.4) + h * 7.0));
    float spark;
    if (sh.pixel) {
      vec2 sub = floor(fract(pt / (cellSize * 4.0)) * 4.0);
      spark = step(mix(0.965, 0.9, uNightness), h) * blink * step(length(sub - floor(vec2(h * 3.9, fract(h * 13.0) * 3.9))), 0.1);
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

vec3 shadeCanopy(Shade sh, float sShadow) {
  float s = sh.s, t = sh.t;
  vec2 pt = sh.pt;
  float m = fbm(pt / 160.0) * 0.5 + 0.5;
  vec3 ground = mix(uNear, uFar, qz(m, 3.0, sh));
  float gust = snoise(vec2(pt.x - t * 40.0, pt.y * 1.6 - t * 8.0) / 220.0);
  ground = mix(ground, uAccent, qz(smoothstep(0.55, 0.9, gust), 2.0, sh) * 0.22);

  vec2 wind = vec2(t * 6.0, t * 2.0);
  float threshold = mix(0.92, 0.38, uCloudCover);
  float away = smoothstep(40.0, 140.0, s) * step(0.001, uCloudCover);
  float density = fbm((pt - wind) / 260.0) * 0.5 + 0.5;
  float freeC = edgeMask(-density, -threshold, 0.05, sh) * away;
  float freeShadow = edgeMask(-(fbm((pt - wind + vec2(14.0, 18.0)) / 260.0) * 0.5 + 0.5), -threshold, 0.06, sh) * away;

  float shadow = max(edgeMask(sShadow, 2.0, 6.0, sh), freeShadow * 0.8);
  ground = mix(ground, uShadow, shadow * 0.32);

  vec3 c;
  if (s <= uBandPlate) {
    c = uPlate;
  } else if (s <= 0.0) {
    c = mix(uPlate, uEdge, qz(smoothstep(uBandPlate, 0.0, s), 2.0, sh));
    c = mix(c, uLine, edgeMask(-s, 3.0, 3.0, sh) * 0.4);
  } else {
    c = mix(ground, uLine, edgeMask(s, 1.2, 1.2, sh) * 0.6);
  }
  vec3 freeColor = mix(uEdge, uLine, 0.7);
  return mix(c, freeColor, freeC * 0.9);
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

void main() {
  vec2 px = vec2(gl_FragCoord.x, uSize.y - gl_FragCoord.y);
  float cellPx = uPixelCell * uScale;
  Shade sh;
  sh.pixel = cellPx >= 1.5;
  vec2 cell = sh.pixel ? floor(px / cellPx) : px;
  vec2 spx = sh.pixel ? (cell + 0.5) * cellPx : px;
  sh.s = sampleS(spx);
  sh.pt = spx / uScale + uSeedOffset;
  float time = uAnimate == 1 ? uTime : 0.0;
  sh.t = sh.pixel ? floor(time * 8.0) / 8.0 : time;
  sh.dither = sh.pixel ? bayer4(cell) : 0.5;

  vec3 c;
  if (uGenerator == 1) {
    float sShadow = sampleS(spx - vec2(14.0, 18.0) * uScale);
    c = fireflies(shadeCanopy(sh, sShadow), sh, spx);
  } else if (uGenerator == 2) {
    c = fireflies(shadeClearing(sh), sh, spx);
  } else {
    c = shadeShore(sh);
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
out vec4 outColor;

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

vec2 rot(vec2 q, float a) {
  return vec2(q.x * cos(a) - q.y * sin(a), q.x * sin(a) + q.y * cos(a));
}

void main() {
  bool pixel = uCellPx >= 1.5;
  vec2 px = vec2(gl_FragCoord.x, uViewport.y - gl_FragCoord.y);
  if (pixel) px = (floor(px / uCellPx) + 0.5) * uCellPx;
  vec2 l = (px - uCenter) / uSpriteScale;
  float c0 = cos(-uHeading), s0 = sin(-uHeading);
  vec2 p = vec2(l.x * c0 - l.y * s0, l.x * s0 + l.y * c0);
  if (pixel) p /= 1.35;

  vec4 c = vec4(0.0);
  float ph = uPhase;
  if (uKind == 0) { // kayak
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
    for (int i = 0; i < 5; i++) {
      float a = float(i) * 1.2566 + ph;
      c = over(c, col, length(p - vec2(cos(a), sin(a)) * 2.8) - 2.0, pixel);
    }
    c = over(c, vec3(0.95, 0.72, 0.2), length(p) - 1.3, pixel);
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
uniform float uCellPx;
uniform vec2 uSize;
out vec4 outColor;
void main() {
  vec2 uv = gl_FragCoord.xy / uSize;
  vec4 a = texture(uCurrent, uv);
  if (uFade >= 1.0) { outColor = a; return; }
  vec4 b = texture(uPrevious, uv);
  if (uCellPx >= 1.5) {
    vec2 cell = floor(vec2(gl_FragCoord.x, uSize.y - gl_FragCoord.y) / (uCellPx * 2.0));
    outColor = uFade > bayer4(cell) ? a : b;
    return;
  }
  outColor = mix(b, a, uFade);
}
`;
