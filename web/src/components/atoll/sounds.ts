// UI sounds from Bencho (bencho.dev), synthesised with Web Audio: no files.
// Every cue plays from a user gesture, so the AudioContext is allowed to start.

import { getState } from "./store";

type Note = {
  hz: number;
  to?: number;
  ms: number;
  gain?: number;
  wave?: OscillatorType;
  cut?: number;
  at?: number;
  atk?: number;
  noise?: BiquadFilterType;
  q?: number;
  glide?: number;
  lin?: boolean;
};

const MASTER = 0.7;

let ctx: AudioContext | null = null;
let noise: AudioBuffer | null = null;

function playNotes(notes: readonly Note[], volume = 1) {
  ctx ??= new AudioContext();
  const c = ctx;
  if (c.state !== "running") void c.resume();
  if (!noise) {
    noise = c.createBuffer(1, Math.floor(c.sampleRate * 2), c.sampleRate);
    const d = noise.getChannelData(0);
    for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1;
  }
  const base = c.currentTime + 0.005;
  for (const n of notes) {
    const t0 = base + (n.at ?? 0) / 1000;
    const t1 = t0 + n.ms / 1000;
    const tg = n.glide ? t0 + n.glide / 1000 : t1;
    let src: AudioBufferSourceNode | OscillatorNode;
    let head: AudioNode;
    if (n.noise) {
      const s = c.createBufferSource();
      s.buffer = noise;
      s.loop = true;
      const f = c.createBiquadFilter();
      f.type = n.noise;
      f.frequency.setValueAtTime(n.hz, t0);
      if (n.to) f.frequency.exponentialRampToValueAtTime(n.to, tg);
      if (n.q !== undefined) f.Q.value = n.q;
      s.connect(f);
      src = s;
      head = f;
    } else {
      const o = c.createOscillator();
      o.type = n.wave ?? "sine";
      o.frequency.setValueAtTime(n.hz, t0);
      if (n.to) o.frequency.exponentialRampToValueAtTime(n.to, tg);
      src = o;
      head = o;
    }
    const g = c.createGain();
    const atk = Math.min((n.atk ?? 4) / 1000, (n.ms / 1000) * 0.6);
    const peak = (n.gain ?? 0.05) * volume;
    g.gain.setValueAtTime(0.0001, t0);
    if (n.lin) g.gain.linearRampToValueAtTime(peak, t0 + atk);
    else g.gain.exponentialRampToValueAtTime(peak, t0 + atk);
    g.gain.exponentialRampToValueAtTime(0.0001, t1);
    let tail: AudioNode = head;
    if (n.cut) {
      const f = c.createBiquadFilter();
      f.type = "lowpass";
      f.frequency.value = n.cut;
      head.connect(f);
      tail = f;
    }
    tail.connect(g).connect(c.destination);
    if (src instanceof AudioBufferSourceNode) src.start(t0, Math.random() * 1.5);
    else src.start(t0);
    src.stop(t1 + 0.02);
  }
}

const CUES = {
  /** Plop: open water takes a splash. */
  splash: [
    { hz: 480, to: 300, glide: 18, ms: 23, gain: 0.064, atk: 1 },
    { hz: 600, to: 900, glide: 40, ms: 61, gain: 0.015, atk: 12 },
    { hz: 960, to: 600, glide: 18, ms: 18, gain: 0.016, atk: 1 },
  ],
  /** Droplet: an icon lands and its island settles. */
  land: [
    { hz: 1400, to: 700, glide: 12, ms: 25, gain: 0.042, atk: 1 },
    { hz: 392, to: 587.33, glide: 60, ms: 300, gain: 0.056, atk: 12 },
    { hz: 2000, ms: 4, gain: 0.042, noise: "lowpass", q: 0.9, atk: 1 },
  ],
  /** Cork: a switch turns on. */
  on: [
    { hz: 900, ms: 9, gain: 0.055, noise: "lowpass", q: 0.9, atk: 1 },
    { hz: 330, to: 660, glide: 60, ms: 82, gain: 0.021, atk: 3 },
    { hz: 990, to: 1485, glide: 20, ms: 75, gain: 0.0046, atk: 30, lin: true },
  ],
  /** Hush: a switch turns off. */
  off: [{ hz: 330, to: 247, ms: 88, gain: 0.03, wave: "sine", cut: 720, atk: 8 }],
  /** Detent: a theme or a preset is chosen. */
  select: [
    { hz: 2800, ms: 8, gain: 0.13, noise: "bandpass", q: 2.2, atk: 1 },
    { hz: 664, to: 415, glide: 18, ms: 20, gain: 0.024, atk: 1 },
  ],
  /** Nib: light taps, picking up an icon, slider steps. */
  tap: [
    { hz: 1900, ms: 12, gain: 0.058, noise: "bandpass", q: 2.5, atk: 1 },
    { hz: 2250, to: 2000, ms: 12, gain: 0.046, atk: 1 },
    { hz: 300, ms: 10, gain: 0.023, atk: 1 },
  ],
  /** Pip: something new appears. */
  appear: [{ hz: 680, to: 930, ms: 34, gain: 0.05, wave: "sine", atk: 3 }],
} satisfies Record<string, Note[]>;

export type Cue = keyof typeof CUES;

export function play(cue: Cue, volume = 1) {
  if (!getState().sound || typeof AudioContext === "undefined") return;
  playNotes(CUES[cue], volume * MASTER);
}

let lastStep = 0;
/** Slider steps tick, at most every 45 ms, so a fast drag doesn't buzz. */
export function playStep() {
  const now = performance.now();
  if (now - lastStep < 45) return;
  lastStep = now;
  play("tap", 0.45);
}
