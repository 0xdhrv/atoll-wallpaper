import { describe, expect, it } from "vite-plus/test";

import { mulberry32 } from "./terrain";
import { steerVisitor, stepVisitor, type Visitor } from "./visitors";

const bounds = { w: 600, h: 400 };
const open = () => 500;

describe("visitor movement", () => {
  it("turns out of a corner under cursor pressure at different frame rates", () => {
    for (const fps of [10, 30, 60, 120]) {
      const rng = mulberry32(17);
      const cursor = { x: 30, y: 30 };
      let v: Visitor = { kind: "birds", x: 0.1, y: 0.1, heading: (-3 * Math.PI) / 4, phase: 0 };
      for (let i = 0; i < 4 * fps; i++) {
        const next = stepVisitor(v, 1 / fps, bounds, [], open, rng, cursor);
        expect(Math.abs(next.heading - v.heading)).toBeLessThanOrEqual(3.5 / fps + 1e-9);
        expect(Math.hypot(next.x - v.x, next.y - v.y)).toBeLessThanOrEqual(30 / fps + 1e-9);
        expect(Math.min(next.x, next.y)).toBeGreaterThanOrEqual(0);
        v = next;
      }
      expect(Math.hypot(v.x, v.y)).toBeGreaterThan(50);
    }
  });

  it("slides out between a shoreline and a screen edge without crossing either", () => {
    const rng = mulberry32(17);
    const field = (p: { x: number }) => 45 - p.x;
    let v: Visitor = { kind: "birds", x: 4.8, y: 0.2, heading: -Math.PI / 4, phase: 0 };
    for (let i = 0; i < 120; i++) {
      v = stepVisitor(v, 1 / 30, bounds, [], field, rng, { x: 0, y: 12 });
      expect(v.x).toBeGreaterThanOrEqual(0);
      expect(field(v)).toBeGreaterThan(40);
    }
    expect(v.y).toBeGreaterThan(50);
  });

  it("settles a chasing cat without twitching at zero distance or the rest threshold", () => {
    const rng = mulberry32(10);
    let v: Visitor = { kind: "cat", x: 75, y: 75, heading: 0, phase: 0 };
    for (let i = 0; i < 360; i++) {
      v = stepVisitor(v, 1 / 30, bounds, [], open, rng, { x: 0, y: 0 });
    }
    expect(Math.hypot(v.x, v.y)).toBeLessThanOrEqual(30);
    const caught = stepVisitor(v, 1 / 30, bounds, [], open, rng, v);
    const jitter = stepVisitor(caught, 1 / 30, bounds, [], open, rng, { x: v.x + 33, y: v.y });
    expect(jitter).toMatchObject({ x: v.x, y: v.y, heading: v.heading });
    expect(jitter.phase).toBeGreaterThan(v.phase);
    expect(stepVisitor(jitter, 1 / 30, bounds, [], open, rng).resting).toBe(false);
  });

  it("brakes on pointer reversals and stops without overshooting", () => {
    const target = { x: 40, y: 120 };
    let v: Visitor = { kind: "birds", x: 100, y: 120, heading: 0, phase: 0 };
    for (let i = 0; i < 60; i++) {
      const next = steerVisitor(v, null, 1 / 30, bounds, [], open, target);
      const before = Math.hypot(v.x - target.x, v.y - target.y);
      expect(Math.hypot(next.x - target.x, next.y - target.y)).toBeLessThanOrEqual(before + 1e-9);
      v = next;
    }
    expect(Math.hypot(v.x - target.x, v.y - target.y)).toBeLessThanOrEqual(6);
    expect(steerVisitor(v, { x: 1, y: 0 }, 1 / 30, bounds, [], open).x).toBeGreaterThan(v.x);
  });
});
