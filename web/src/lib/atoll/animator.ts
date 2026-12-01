// Land grows, sinks and slides between layouts. Ported from Atoll/Core/Animator.swift.

import { shapeFromRect, type Rect, type TerrainShape } from "./terrain";

type Easing = (x: number) => number;

const clamp01 = (x: number) => Math.min(Math.max(x, 0), 1);
export const ease = {
  linear: (x: number) => x,
  in: (x: number) => x * x * x,
  out: (x: number) => 1 - (1 - x) ** 3,
  inOut: (x: number) => (x < 0.5 ? 4 * x * x * x : 1 - (-2 * x + 2) ** 3 / 2),
  /** Overshoots by about 8% and settles: land "pops" up. */
  outBack: (x: number) => 1 + 2.2 * (x - 1) ** 3 + 1.2 * (x - 1) ** 2,
} satisfies Record<string, Easing>;

interface Track {
  from: Rect;
  to: Rect;
  fromT: number;
  toT: number;
  start: number;
  easing: Easing;
}

const lerp = (a: number, b: number, x: number) => a + (b - a) * x;
const sameRect = (a: Rect, b: Rect) => a.x === b.x && a.y === b.y && a.w === b.w && a.h === b.h;

export class TerrainAnimator {
  static readonly duration = 0.6;
  private tracks = new Map<string, Track>();
  private sinkCounter = 0;

  /** Moves shorter than this slide; longer moves sink and regrow. Points. */
  constructor(public slideThreshold = 120) {}

  private state(track: Track, now: number) {
    const x = track.easing(clamp01((now - track.start) / TerrainAnimator.duration));
    return {
      rect: {
        x: lerp(track.from.x, track.to.x, x),
        y: lerp(track.from.y, track.to.y, x),
        w: lerp(track.from.w, track.to.w, x),
        h: lerp(track.from.h, track.to.h, x),
      },
      t: lerp(track.fromT, track.toT, x),
    };
  }

  private finished = (track: Track, now: number) => now - track.start >= TerrainAnimator.duration;

  /** Sets new target rects by id. With `animate` false every shape jumps to its end state. */
  setTarget(rects: readonly { id: string; rect: Rect }[], now: number, animate: boolean) {
    const still = now - TerrainAnimator.duration;
    if (!animate) {
      this.tracks = new Map(
        rects.map(({ id, rect }) => [
          id,
          { from: rect, to: rect, fromT: 1, toT: 1, start: still, easing: ease.linear },
        ]),
      );
      return;
    }
    const next = new Map<string, Track>();
    const incoming = new Map(rects.map(({ id, rect }) => [id, rect]));
    for (const [id, track] of this.tracks) {
      const cur = this.state(track, now);
      const target = incoming.get(id);
      if (target && track.toT > 0) {
        if (sameRect(target, track.to)) {
          next.set(id, track);
          continue;
        }
        const dx = target.x + target.w / 2 - (cur.rect.x + cur.rect.w / 2);
        const dy = target.y + target.h / 2 - (cur.rect.y + cur.rect.h / 2);
        if (Math.hypot(dx, dy) < this.slideThreshold) {
          next.set(id, {
            from: cur.rect,
            to: target,
            fromT: cur.t,
            toT: 1,
            start: now,
            easing: ease.inOut,
          });
        } else {
          next.set(this.sinkKey(id), {
            from: cur.rect,
            to: cur.rect,
            fromT: cur.t,
            toT: 0,
            start: now,
            easing: ease.in,
          });
          next.set(id, {
            from: target,
            to: target,
            fromT: 0,
            toT: 1,
            start: now,
            easing: ease.outBack,
          });
        }
      } else if (track.toT > 0) {
        // Removed: sink where it stands.
        next.set(this.sinkKey(id), {
          from: cur.rect,
          to: cur.rect,
          fromT: cur.t,
          toT: 0,
          start: now,
          easing: ease.in,
        });
      } else if (!this.finished(track, now)) {
        next.set(id, track);
      }
    }
    for (const { id, rect } of rects) {
      if (!next.has(id)) {
        next.set(id, { from: rect, to: rect, fromT: 0, toT: 1, start: now, easing: ease.outBack });
      }
    }
    this.tracks = next;
  }

  private sinkKey(id: string) {
    this.sinkCounter += 1;
    return `${id}#sink${this.sinkCounter}`;
  }

  shapes(now: number): TerrainShape[] {
    const out: TerrainShape[] = [];
    for (const id of [...this.tracks.keys()].toSorted()) {
      const s = this.state(this.tracks.get(id)!, now);
      if (s.t > 0.0001) out.push(shapeFromRect(s.rect, s.t));
    }
    return out;
  }

  isAnimating(now: number): boolean {
    for (const t of this.tracks.values()) if (!this.finished(t, now)) return true;
    return false;
  }

  /** Drops fully sunk tracks. */
  prune(now: number) {
    for (const [id, t] of this.tracks)
      if (t.toT <= 0 && this.finished(t, now)) this.tracks.delete(id);
  }

  get settledRects(): Rect[] {
    return [...this.tracks.keys()]
      .toSorted()
      .map((id) => this.tracks.get(id)!)
      .filter((t) => t.toT > 0)
      .map((t) => t.to);
  }
}
