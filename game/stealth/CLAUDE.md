# Stealth game (`game/stealth/`)

Read `README.md` (controls, systems, files) and, for characters, weapons and clips, `CHARACTERS.md` before
changing anything. How the scripts connect is in "The game" section of the root `ARCHITECTURE.md`.

## Where things are

- `levels/chN_*.py` chapter source; `scripts/` exploring, menu, opening, player and wardens;
  `battle/` rules (`rules.lua`, `data.lua`, no engine calls) and their staging (`view.lua`, `ui.lua`);
  `sequences/` timelines; `story/` Ink conversations (run by `scripts/ink.lua`, tested by
  `scripts/test_ink.lua`; a level's `dialogue` is then only the fallback); `fx/` effects; `ui/` RML; `shaders/` sky and grade; `tools/` generators

## Generated files (don't edit by hand)

| Generator | Writes |
| --- | --- |
| `tools/build_level.py` (runs the `*_entities.py`, `cutouts.py` and `boss_stages.py`) | `scenes/` of the chapters, `scripts/levels/`, `scripts/clips.lua`, `materials/` (most), `textures/`, `models/cutouts/`, `models/stages/`, `ui/veil.rml`, `ui/img/veil_*.png` |
| `tools/build_menu.py`, `tools/build_opening.py` (after `build_level.py`) | `scenes/menu.scene.json`, `scenes/opening.scene.json` |
| `tools/gen_textures.py` | `textures/surfaces/` |
| `tools/gen_victory.py` (run by Blender, headless; needs the local Mixamo dance clips) | `game/assets/models/player/animations/dance/routines/` (local only) |
| `tools/gen_weapons.py` | `models/weapons/`, `materials/weapon_*` |
| `tools/gen_guitar.py` (run by Blender, headless) | `models/weapons/guitar.*` |
| `tools/gen_opening_art.py` | `ui/opening/`, `ui/opening.rml` |
| `tools/gen_portrait_art.py` | `ui/portraits/` |
| `ui/build.py` (colours from `ui/palette.lua`), `ui/gen_art.py` | `ui/battle.rml`, `ui/hud.rml`, `ui/hype.rml`, `ui/hype_theme.lua`; `ui/img/` |
| `ui/gen_rhythm.py` | `ui/rhythm.rml`, `ui/img/rhythm_*.png` |
| `tools/gen_rhythm_sfx.py --install` | `audio/key_*.wav` |
| `tools/gen_beatmaps.py` (needs the local music for its entries) | `battle/beatmaps.lua` |
| `tools/gen_duel_charts.py` (needs the local stems and numpy) | `battle/duel_charts.lua` |
| `tools/gen_ether_maps.py` (needs the local beat mapper saves) | `battle/ether_maps.lua` |
| `ui/gen_ether.py` | `ui/ether.rml` |
| `tools/gen_rally_charts.py` (needs the local stems, numpy, soundfile and the drum beat map) | `battle/rally_charts.lua` |
| `ui/gen_rally.py` | `ui/rally.rml` |
| `tools/gen_loudness.py` (needs the local music for its entries) | `battle/loudness.lua` |
| `ui/gen_combat_art.py` | `ui/img/` timing shards |
| `ui/gen_pad_art.py` | `ui/img/pad_*.png` |
| `fx/effekseer/gen_efk.py` | `fx/effekseer/` |
| `tools/gen_audio.py`, `tools/gen_music.py` at the repo root | `audio/*.wav` |

- Files in `sequences/` are tuned by hand or in the editor; don't regenerate them.
- Run `build_level.py` after changing a level, a model, weapon or clip. Scene IDs, key bindings and
  post processing settings all come from it.

## Assets

- Scene builders use a local track or sample under `game/assets/` when present and fall back to the committed
  audio, so output differs between machines. Check the diff of regenerated scenes before committing.
- Without the local models the game can't show its characters ("Needed locally" in `README.md`).
- Credits for downloaded samples: `audio/CREDITS.md`.

## Pitfalls

- Secret mechanic: while a move waits for the drums the enemy swings freely, and no
  parry stops it (`tuning.rest` in `battle/data.lua`).
  Players are meant to find it out: keep it out of the game's text and the README.
- Walking and sight are computed in `scripts/world.lua` from boxes, not by physics or by the
  renderer's shadows.
- Keep in step: `VOICES` in `tools/audio_entities.py` with `VOLUME` in `battle/sfx.lua`.
- A new character model needs its mesh height in `MODEL_HEIGHT` (`battle/view.lua`), for the battle camera.
- `battle/victory.lua` keeps each jingle's beat and last hit (`TRACKS`), and `HIT` there and in
  `tools/gen_victory.py` is when a routine's closing pose lands; change them together with the music.
- A change to a level's layout must keep its combat hubs clear (`build_level.py` asserts it).
- Input goes through `scripts/input.lua` as well as the scenes' key schemes: give a new key a pad button and a
  pad prompt (`Input:say`) too. `tools/testing/pad_test.lua` plays with a pretend pad.
- `0.45` contact fraction in attack sequences and `scripts/anim.lua` go together.
- Test scripts and the editor preview drive the game through `RaidDirector`, `RaidMenu` and `RaidOpening`
  (`injected`, `held`); keep those names working.
- Saves are `scripts/save.lua` (format and where it goes: "Saves" in `README.md`), headless tests in
  `scripts/test_save.lua`. Anything new that counts as progress goes into its slot data; bump `VERSION`
  only when old files would be read wrongly.
- Battle rules have headless tests: `texlua battle/test_rules.lua` (or `lua`), `battle/test_duel.lua`, `battle/test_ether.lua`,
  `battle/test_rally.lua`.
