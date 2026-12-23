---
name: design-atoll-scene
description: Design a high-quality live wallpaper scene for Atoll over MCP - pick a generator, build the seven-colour palette, preview it by day, by night and up close, fix it, then save it. Use when asked to make, restyle or improve an Atoll wallpaper, scene or theme.
---

# Design an Atoll scene

Atoll draws the scene for you: coasts, waves, tree crowns, light and motion. Your job is the
idea, seven colours and a few choices. Almost every weak scene fails on colour, so spend the
effort there.

## Steps

1. **Name the place in one sentence**, with a time, a weather and one surprising colour:
   "black-sand cove at noon, cold green water, copper glints". A theme word alone ("space",
   "cyberpunk") gives a generic scene. Turn it into ground, open space and trees first.
2. **Pick the generator** by what surrounds the icons (table below).
3. **Read two finished scenes** with that generator: `list_scenes`, then `get_scene`. Copy their
   lightness steps, never their hues.
4. **Build the palette** in the order below.
5. **`preview_scene` with the inline `scene`.** A draft comes back as a sheet: day, night,
   isometric, and a close-up at real size, with a list of `notes` that measure the colours.
6. **Look at the picture** and answer the checklist. Fix every note, or be able to say why the
   scene is better without the fix. Change one or two colours at a time, then preview again.
   Expect two to four rounds; a first draft is rarely the best one.
7. **`create_scene`** once the sheet is right. Use a new id. Never replace a scene the user did not
   ask you to change.

## Generators

| Generator | Icons sit on | Around them | Good for |
| --- | --- | --- | --- |
| `shore` | an island | water with foam and waves | coasts, lakes, ice, lava, anything liquid |
| `canopy` | a cloud | open ground far below, cloud shadows | meadows, fields, sky, snow seen from above |
| `clearing` | open ground | tree crowns | forests, orchards, blossom, coral thickets |
| `clearing` + style `dunes` | hollow in the sand | rippled dunes | deserts, salt flats, the moon |
| `shore` + style `ink` | paper | pen strokes on pale paper | maps, sketches |

The shapes cannot change, only what they stand for. Do not promise the user buildings, planets or
people.

## Palette

Lightness (L) is OKLCH lightness, 0 to 100. Choose colours in this order:

1. **`far`** covers most of the screen, so it sets the mood. Pick it first. L 35 to 70 by day,
   chroma no more than about 0.15. Neon here is tiring within a minute.
2. **`near`** is `far` lifted: 8 to 20 L lighter, hue turned 5 to 25 degrees toward the light
   (blue toward cyan, green toward yellow, red toward orange). That turn is what makes water
   look deep and trees look sunlit. The same hue made lighter looks flat.
3. **`plate`** sits under white filenames: L 45 to 56, muted (chroma under 0.11), and on a
   different side of the colour wheel from `far`, warm against cool or the reverse. It must reach
   4.5:1 against white. A passing plate is always a mid-dark tone, so describe it that way: wet
   sand, slate, moss, not white snow.
4. **`edge`** is `plate` in the light: 5 to 25 L lighter, same hue.
5. **`line`** draws the coast. `shore`: foam, L 80 to 100, almost white, with a breath of `near`.
   `canopy`: the lit top of the cloud, L 88 or more. `clearing`: the shadow under the first trees,
   *darker* than `near` by 12 L or more. `ink`: the pen, L under 35.
6. **`accent`** is the one surprise: sparkles, blossom, sunlit leaves. It covers little, so it may
   be the brightest or oddest colour. For `clearing` keep it the lit side of a leaf: 10 to 25 L
   above `near`.
7. **`shadow`** is `far` in the dark: 10 to 30 L darker, hue turned toward blue or purple. Never
   black or grey.

Three hue families are enough: ground, open space, accent.

**Night.** Leave `dusk` out at first. Atoll derives dawn, dusk and night from the day colours. If the
night tile looks muddy, add `dusk` (it is the *night* palette): every colour 8 to 25 L darker than
by day, chroma down by a third, hues toward blue, `far` at L 25 to 42. Keep `accent` warm and light:
it becomes the stars and lanterns.

## Life

- One `visitor`, or none. On `shore`: kayak, sailboat, duck, seal, koi, turtle. Over ground or
  trees: kiteFlier, butterflies, cat, tumbleweed (`dunes`). Anywhere: birds, petals, leaves.
- One to three `decorations`, all from the same place. `shore`: rock, palm (on land), reed, lilyPad and
  coral (in the shallows), iceberg. `canopy`: flower, rock, yarn, pawPrints. `dunes`: cactus, rock.
  Leave them out of a painted `clearing`: they would stand on the treetops.
- Visitors and decorations keep their own colours; the palette does not tint them by day.
- Reeds with icebergs, or palms by a cold lake, look like a mistake.
- `bands.near` is how far the shallows reach, 60 by default. 40 to 50 gives a steep, deep pond; 80
  to 110 gives a wide lagoon. Leave `plate` and `line` at their defaults.

## Settings

`create_scene` takes `settings` for the sliders; `preview_scene` takes the same. Defaults are good:
pixel art on, pixel size 3. Try 2 for fine detail and 4 or 5 for a chunky look; above 5 small sprites
fall apart. On `shore`, `winding` 15 to 35 looks natural. `isometric` is app-wide, so ask before
changing it for the user.

## Checklist

Look at the sheet, not at the hex codes:

- **Day:** Squint. Do ground and open space separate at once? Is there a clear light, middle and
  dark? Is `far` calm enough to sit behind windows all day?
- **Night:** Is it darker and quieter, with the ground still readable? Does it look like the same
  place?
- **Isometric:** Do cliffs, trees or clouds have a lit side and a dark side?
- **Close-up:** Do waves, leaves and sprites read as shapes, without confetti? Would white
  filenames be easy to read on the ground?
- **Idea:** Would someone guess the sentence from step 1? Is it different from the built-in
  scenes?

## Worked example

"Black-sand cove at noon, cold green water, copper glints."

```json
{
  "id": "copper-cove",
  "name": "Copper Cove",
  "generator": "shore",
  "palette": {
    "plate": "#6C5549",
    "edge": "#947A6A",
    "line": "#E3F3EB",
    "near": "#4B9779",
    "far": "#0F635B",
    "accent": "#FBA962",
    "shadow": "#042E3B"
  },
  "bands": { "near": 80 },
  "visitor": "seal",
  "decorations": ["rock"]
}
```

Dark warm ground against cold water, `near` turned toward yellow-green, `shadow` toward blue, and one
warm accent that nothing else uses.

When you finish, tell the user the scene's name and the idea in one line, and offer one concrete
variation, such as a night palette or a chunkier pixel size.
