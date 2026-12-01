# Making sprites for Deskmates

Each session shows up as a small pixel character at a desk. You can replace the built-in
characters with your own. Changes appear in the studio within a second, with no restart.

## Where the files go

```
~/Library/Application Support/Deskmates/Characters/<name>/
    <name>.json   manifest (any single .json works; <name>.json is preferred)
    <name>.png    sprite sheet named by the manifest's "image"
```

Menu bar > Characters > **Open Characters Folder** creates the folder. If the folder is empty,
it also copies the two built-in characters (`claude-default`, `codex-default`) into it as a
starting point. A folder with the same name as a built-in character replaces it. Pick a
character per agent under Menu bar > Characters.

If a manifest has a problem, the Characters menu lists it (the first five) and the log
(`subsystem app.deskmates`, category `sprites`) has all of them. A broken character never
breaks the studio: the agent falls back to its default character.

## Frame size and grid

- Frames are **32 × 32 px** (any size works, but the room is laid out for 32 × 32).
- Frames sit on a grid, read left to right, then top to bottom. Frame 0 is the top left.
  The built-ins use 8 columns.
- Leave the background transparent.
- The character faces the viewer and sits behind a desk. The desk top hides everything below
  **row 23**, and a laptop covers columns 11–20 from row 17 down. Keep the face in rows 6–17
  and the hands at rows 20–22 at the sides (columns 8–10 and 21–23).
- Columns 23–31, rows 0–9 (top right) are free for status icons: thought dots, a terminal,
  a globe, "z".

The studio scales every pixel by 2, 3 or 4 with nearest-neighbour sampling. Draw at 1×; never
export a scaled-up sheet.

## Animations

The manifest maps animation names to frame lists:

```json
{
  "name": "my-claude",
  "frameSize": [32, 32],
  "image": "my-claude.png",
  "animations": {
    "idle":     { "frames": [0, 0, 0, 1], "fps": 4, "loop": true },
    "typing":   { "frames": [5, 6], "fps": 8 },
    "enter":    { "frames": [21, 22, 23, 22], "fps": 8 }
  },
  "variants": [ { "#FFA300": "#FF77A8" } ]
}
```

`fps` defaults to 4 and `loop` to true. Only **`idle` is required**. Any missing animation
falls back as shown below, ending at `idle`, so a sheet with only `idle` works.

| Name         | When                                 | Falls back to |
|--------------|--------------------------------------|---------------|
| `idle`       | idle, arriving, leaving (seated)     | (required)    |
| `thinking`   | after a prompt, between tools        | idle          |
| `typing`     | Edit / Write / apply_patch           | idle          |
| `terminal`   | Bash                                 | typing        |
| `reading`    | Read / Grep / Glob                   | idle          |
| `browsing`   | WebFetch / WebSearch                 | reading       |
| `delegating` | Task / subagents                     | thinking      |
| `tool`       | MCP and other tools                  | typing        |
| `waiting`    | needs your approval or input         | idle          |
| `done`       | finished a turn                      | idle          |
| `error`      | a tool or the turn failed            | idle          |
| `sleeping`   | no events for 10 s                   | idle          |
| `enter`      | walking from the door to the desk    | `walk`, idle  |
| `leave`      | walking back out                     | `walk`, `enter`, idle |

`enter` and `leave` repeat for as long as the character walks. The door is on the right:
draw `enter` walking left (or facing the viewer) and `leave` walking right. Without a `leave`,
the studio mirrors the `enter` frames for the walk out. `sleeping`
shows only its first frame, because the studio stops animating completely when everyone
sleeps (that is how it stays at ~0% CPU).

Animations that point at missing frames, have no frames, or have fps outside 0–60 are skipped
with a warning. The rest of the sheet still loads.

### Palette variants

When two sessions of the same agent run at once, the second one gets variant 1, the third one
variant 2, and so on. `variants` is a list of colour maps (`"#RRGGBB": "#RRGGBB"`, exact
matches). Without `variants`, the studio rotates the hue of strongly saturated colours instead.

## Palette tips

- Use 16 colours at most. The built-ins use the PICO-8 palette:
  `#000000 #1D2B53 #7E2553 #008751 #AB5236 #5F574F #C2C3C7 #FFF1E8
   #FF004D #FFA300 #FFEC27 #00E436 #29ADFF #83769C #FF77A8 #FFCCAA`.
- Give the whole silhouette a 1 px dark outline so it reads on the lavender wall and the
  brown desk.
- Keep loops short: 2–4 frames. Small moves (1 px) look better than big ones at this size.
- Put the colours you want swapped (clothes) in `variants`. Leave skin and outline alone.

## Exporting from free editors

### Piskel (free, in the browser: piskelapp.com)

1. New sprite, resize to 32 × 32.
2. Draw each frame. Put all frames of all animations in one sprite, in a fixed order.
3. Export > PNG > **Spritesheet**, columns = 8 (or any number), no scaling (1×).
4. Write the manifest by hand: `frameSize` `[32, 32]`, then list frame numbers per animation
   (frame 0 is the first frame in Piskel's list).

### LibreSprite or Pixelorama (free)

- LibreSprite: File > Export Sprite Sheet, layout "By rows" with a fixed column count, no
  scaling. It can also write Aseprite-style JSON (see below).
- Pixelorama: File > Export > Spritesheet, set columns, scale 100%. Write the manifest by hand.

### Aseprite

Tag frame ranges with the animation names above (`idle`, `typing`, `enter`, …), then:

```sh
aseprite -b char.aseprite --sheet char.png --data char.json --format json-array --list-tags
```

Deskmates reads that JSON as is:

- frame rectangles come from `frames[].frame`, the image from `meta.image`;
- each tag in `meta.frameTags` becomes an animation (`from`…`to`; `reverse` and `pingpong` work);
- `fps` = 1000 / the average frame `duration` in the tag;
- tags named `enter` and `leave` default to `loop: false`; everything else loops.

You may add a top-level `"animations"` or `"variants"` object to the same file. A top-level
`animations` replaces the tags, so you can fine-tune fps and loop.

## Regenerating the built-ins

The placeholder art is code: `swift scripts/make_placeholder_sprites.swift` rewrites
`App/Resources/Sprites/` (characters, the "you" character, and the room tiles).
