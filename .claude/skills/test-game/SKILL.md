---
name: test-game
description: Test the stealth game's vertical slices (boot, stealth, combat, chapter runs) for errors, looks, frame time and audio. Use before merging a change to the game or engine, or when asked to test the game.
---

# Test the game's vertical slices

## 1. Pick the slices the change touches

| Changed | Slices |
|---|---|
| opening, menu, settings, saving | `boot` |
| level builder, levels, wardens, player movement, world art, post effects | `stealth`, `chapter:<each touched>` |
| `battle/`, skills, combat spots, combat sequences | `combat` |
| chapter goals, boss | `chapter:<name>` |
| engine, sound, music | `boot stealth combat` |

Chapters: `raid`, `study`, `ch3_weak_island`, `ch4_diamond`. Run only what is affected.

## 2. Run

Build first if C++ changed (`tools\testing\build.ps1`). From the repository root:

```powershell
python tools\testing\slices.py stealth combat --out <scratch dir>
```

Each slice runs twice (effects only, then music only), so allow twice its length: boot 50 s, stealth 30 s,
combat 90 s, chapter 150 s. Run it in the background if it will take over two minutes.

A slice fails on: crash or log errors, a goal not reached, 99th percentile frame over 16.7 ms, a stall over
250 ms outside loading, a sound or input with no audio within 150 ms, music that does not match the wired
track (wrong or doubled), 3 s of silence, clipping, or effects under the music.

For changes to player movement or animation, also run the movement check (walk, strafe, run, crouch,
turns) and look for `[move] RESULT PASS` in `<dir>\move.log`:

```powershell
tools\testing\run.ps1 -Tag move -OutDir <dir> -Scene game/stealth/scenes/raid.scene.json -TestScript tools/testing/movement_test.lua -Seconds 35 -Shots 8,11,14,17,20,23
```

## 3. Look at the screenshots

The script cannot judge looks. Open the `*-music-*.png` screenshots of each slice and check:

- **All:** UI text present, not cut off or stretched; nothing missing, pink or giant; hero visible and sharp.
- **boot:** menu items readable; the level loads after New Game.
- **stealth:** world readable in the dark; objective and visibility meters shown; no vision cones.
- **combat:** side view, both fighters in frame; no fighter or camera in a wall; lanes clear of both.
- **chapter:** the boss fight happens where there is one; the goal is reached.

A screenshot that breaks a line fails the slice, even if the script passed.

## 4. Report only

Do not fix anything. For each failure give the slice, the line from the script or the checklist, and the
screenshot or WAV path, then wait for the user.

Dialogue and story are out of scope: a chapter run ends when the goal is reached.

## Never checked here

Say so in the report: a constant audio delay (the clocks are lined up from the sounds themselves, so only
sounds which are late or missing compared with the others show), real keys and mouse (inputs come from the test script), how the audio sounds or
feels, parry timing by hand, walking movement and footsteps (the script teleports).
