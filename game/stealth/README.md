# The Raid (four chapters)

A young vampire trainee, a wizard under Balthazar's hypnosis without knowing it, goes from
raiding the wizards' island to breaking the Diamond: The Raid, The Study, Weak Island and The
Diamond. Each chapter ends at its goal with a dialogue which leads into the next one.

Run `Game.exe` from a build of this repo; `game/game.app.json` starts `game/stealth/scenes/raid.scene.json`.

## Controls

| Key | Action |
| --- | --- |
| WASD | Sneak (in shadow) or walk, relative to the camera |
| Shift | Run (wardens within a few steps hear you) |
| Mouse | Look |
| E | Shadow strike: behind a warden, close, while hidden |
| Esc | Release or capture the mouse |
| R | Restart |
| Enter / Space | Continue |
| 1 / 2 | Pick a reply |
| 1 - 4 | On the opening card: jump to that chapter |

## Battles

A warden who fills their alert meter chases you and starts a fight when they reach you; a shadow
strike starts one with a free hit for you. Each chapter's goal is guarded by a boss. Winning puts
the enemy to sleep; losing restarts the level.

| Key | In a fight |
| --- | --- |
| W / S, Enter or Space, 1 - 6 | Choose a skill |
| Space | As your blow lands: perfect hit |
| Q or Space | Dodge |
| E or F | Parry (tighter window; parry every hit to counter) |

The rules are in `battle/rules.lua` and `data.lua`; `battle/view.lua` stages them.

## Stealth

Ward lamps and warden lanterns make you visible; walls block them. Below the threshold you are
"Hidden". A warden sees you inside its view cone if nothing is in the way and you are lit enough for
the distance. Very close in front counts as seen even in the dark.

## Files

- `levels/chN_*.py`: one chapter each: layout, lamps, patrols, colours and all of its text.
- `scripts/config.lua`: gameplay tuning, shared by all chapters.
- `tools/build_level.py`: checks every chapter (patrols clear, goal reachable) and generates
  `scenes/`, `scripts/levels/`, `materials/` and `textures/`. Run it after editing a level and
  don't hand-edit those. Key bindings live in the scenes it generates.
- `scripts/raid.lua` (flow, player, camera), `wardens.lua`, `world.lua` (collision, sight, light),
  `ui/hud.rml`.

A chapter may have up to 16 lamps and 8 wardens (the renderer's light limits).

## Needed locally

`game/assets/` is not in git. The level needs `game/assets/models/player/player.fbx`, its textures
and `game/assets/materials/player/Akai_MAT.anim.rmat`.

## Placeholders and limits

- Everyone, wizard included, is the same model with a different tint. Walls and props are cubes.
- Extra character clips are picked up by file name from `game/assets/models/player/animations/`
  when `build_level.py` runs (`scripts/clips.lua`).
- Lamp light has no shadows, so the floor behind a pillar can look lit while you count as hidden.
- Walking is blocked by boxes in Lua (`level.lua`), not by the physics engine.

## Music

Levels use `game/assets/music/{battle,boss,boss_final}.wav` (kept out of git) when `tools/build_level.py`
finds them, and the generated loops otherwise. ALUT reads WAV only, so convert MP3s with ffmpeg.
