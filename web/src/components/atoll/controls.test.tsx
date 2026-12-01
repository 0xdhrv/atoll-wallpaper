// @vitest-environment jsdom
import { cleanup, render } from "@testing-library/react";
import { createAgent } from "@ui-sdk/react/agent";
import { afterEach, expect, test } from "vite-plus/test";

import {
  DesktopControls,
  IslandControls,
  LegibilityControls,
  PixelControls,
  ShapeControls,
  ThemePicker,
  TimeControls,
  VisitorControls,
} from "./Controls";
import { SoundToggle } from "./SoundToggle";
import { getState, setState } from "./store";

HTMLElement.prototype.showPopover = function () {};
HTMLElement.prototype.hidePopover = function () {};
Element.prototype.getAnimations = () => [];
Element.prototype.scrollIntoView = function () {};
Element.prototype.checkVisibility = () => true;
globalThis.ResizeObserver ??= class {
  observe() {}
  unobserve() {}
  disconnect() {}
};

afterEach(cleanup);

test("an agent can find and change every control", async () => {
  const agent = createAgent();
  // The stage marks the desktop ready once it has laid out; there's no stage here.
  setState({ ready: true });
  render(
    <>
      <SoundToggle />
      <DesktopControls />
      <ThemePicker />
      <ShapeControls />
      <TimeControls />
      <PixelControls />
      <VisitorControls />
      <LegibilityControls />
      <IslandControls />
    </>,
  );

  const components = agent
    .snapshot()
    .filter((entry) => !entry.offPage && entry.component !== "more");
  for (const entry of components) {
    expect(entry.label, `${entry.component} ${entry.ref} has no name`).toBeTruthy();
  }
  const labels = components.map((entry) => entry.label);
  for (const label of [
    "Sound",
    "New folder",
    "Clean up",
    "Make a mess",
    "Reset",
    "Theme",
    "Distance from icons",
    "Winding coast",
    "Time",
    "Night",
    "Follow the clock",
    "Pixel art",
    "Pixel size",
    "Ambient visitors",
    "Take the helm",
    "Wallpaper brightness",
    "Show icon outlines",
    "Name islands after their folder",
  ]) {
    expect(labels, `${label} is missing from the snapshot`).toContain(label);
  }

  const theme = components.find((entry) => entry.label === "Theme");
  const desert = theme?.items?.find((item) => item.label.startsWith("Desert"));
  expect(desert, "Desert is not among the Theme items").toBeTruthy();

  const result = await agent.act({
    steps: [
      { ref: "Theme", action: "setValue", args: [desert!.value] },
      { ref: "Distance from icons", action: "setValue", args: [100] },
      { ref: "Pixel art", action: "setChecked", args: [false] },
      { ref: "Night", action: "press" },
      { ref: "New folder", action: "press" },
    ],
  });
  expect(result.error?.message).toBeUndefined();
  expect(result.ok).toBe(true);

  const s = getState();
  expect(s.themeId).toBe("desert");
  expect(s.settings.distance).toBe(100);
  expect(s.settings.pixelArt).toBe(false);
  expect(s.light).toEqual({ mode: "manual", minutes: 23 * 60 });
  expect(s.items.map((item) => item.name)).toContain("untitled folder");
});
