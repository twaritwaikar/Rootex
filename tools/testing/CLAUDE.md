# Test tooling (`tools/testing/`)

Usage is in `README.md`; which checks to run for a change is in `.claude/skills/test-game/SKILL.md`.

## Key files

- `build.ps1` queued build; `run.ps1` run a private copy, screenshot its window, stop only that process
- `slices.py` plays boot, stealth, combat and chapter slices and judges log, goals, frame time and audio,
  with `slice_driver.lua` as the in-game script
- `perf.py` plays free roam and a fight (`perf_driver.lua`) and reports frame times per system and GPU pass
  against budgets, hitches and shaking, with a Chrome trace; `run.ps1 -Window x,y,w,h` sets the resolution
- `movement_test.lua` checks walk, strafe, run, crouch and turns; look for `[move] RESULT PASS` in the log
- `pad_test.lua` plays menu, exploring, pause, a fight, the boss and dialogue with a pretend game pad; run from
  the opening scene with `RTX_MENU=1 RTX_CINEMATIC=1` and look for `[pad] RESULT PASS`
- `mouse_test.lua` turns the exploring camera and points and clicks with an injected mouse through every screen
  that takes it, checks the cursor's state on each, the parry click, resting cursors, stray clicks and the
  replies by keys and wheel; run in `raid.scene.json` with `RTX_SAVE_DIR` set, look for `[mouse] RESULT PASS`
- `idle_test.lua` watches the legs of everyone standing, roaming and in a fight with each kind of enemy, for
  jitter; run it in each chapter's scene and look for `[idle] RESULT PASS`
- `graphics_test.lua` works the Graphics page by keys and pad; run from the menu scene with `RTX_MENU=1` and
  again in a level for the pause menu, with `RTX_SAVE_DIR` set; `GFX_STEPS` picks what runs (see its head);
  look for `[gfx] RESULT PASS`

`ether_test.lua` (run.ps1 `-TestScript`, in `raid.scene.json`) plays the ether combat to victory, or with a
pretend pad, a pause or a defeat (see its head); look for `[ether] RESULT PASS`.

`rally_test.lua` (run.ps1 `-TestScript`, in `raid.scene.json`) plays the rally combat to victory or defeat (see its
head); look for `[rally] RESULT PASS`. `debug_preview_test.lua` shows the F1 panel's examples in a rally fight.

`duel_test.lua` (run.ps1 `-TestScript`) plays an instrument duel; `duel_sync.py` measures a recording of it
for layer sync, gains and clipping. Both say how at the top.

## Environment variables

| Variable | Effect |
| --- | --- |
| `RTX_TEST_SCRIPT` | Lua file whose `update(ms)` runs each frame; skips the cinematic and menu; leaves save and debug settings alone |
| `RTX_CINEMATIC`, `RTX_MENU` | `1` keeps the cinematic or menu in a test run; `RTX_CINEMATIC=0` turns it off |
| `RTX_PERF=<file>` | The engine writes each frame's CPU and GPU times and positions there |
| `RTX_SEQUENCE` | Start at one `*.seq.json` |
| `RTX_BAKE_PROBES=1` | Bake the light probes of every scene opened, into `<scene>.probes.json` |
| `RTX_SAVE_DIR` | Another folder for the save slots, volume and graphics settings (default `%LOCALAPPDATA%\TheRaid`). Use a throwaway one to test saving |
| `RTX_DEBUG_SETTINGS` | Another file for the debug panel settings |
| `RTX_NO_SAVE=1` | Don't write back the `*.app.json` settings (window size), nor saves unless `RTX_SAVE_DIR` is set |
| `RTX_NO_FOCUS`, `RTX_WINDOW`, `RTX_DPI_AWARE` | Window placement (set by `run.ps1`). `RTX_NO_FOCUS` also keeps the game off the real mouse, moving and clicking |
| `ALSOFT_DRIVERS` | `run.ps1` defaults it to `null` (silent) |

## Rules

- Keep runs muted unless the test is about sound.
- `run.ps1` without `-TestScript` reads the player's saves (it never writes them) and uses their debug
  settings (`RTX_NO_SAVE` doesn't cover those); pass a script or set `RTX_SAVE_DIR` and `RTX_DEBUG_SETTINGS`.
- Don't send desktop input to drive the game; use a test script. Don't stop game processes you didn't start.
- A new worktree has no `game/assets/`, so runs there lack the models and local audio.
