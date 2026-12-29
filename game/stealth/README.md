# The Raid (first playable slice)

You are a young vampire trainee raiding the wizards' island at night. Cross the walled courtyard
and reach the ward stone by Balthazar's study door.

Run `Game.exe` from a build of this repo; `game/game.app.json` starts `game/stealth/scenes/raid.scene.json`.

## Controls

| Key | Action |
| --- | --- |
| WASD | Move, relative to the camera |
| Shift | Run (wardens within a few steps hear you) |
| Mouse | Look |
| E | Shadow strike: behind a warden, close, while hidden |
| Esc | Release or capture the mouse |
| R | Restart |
| Enter / Space | Continue |
| 1 / 2 | Pick a reply |

## Stealth

Ward lamps and warden lanterns make you visible; walls block them. Below the threshold you are
"Hidden". A warden sees you inside its view cone if nothing is in the way and you are lit enough for
the distance. Very close in front counts as seen even in the dark. A full alert meter restarts the level.

## Files

- `scripts/config.lua`: gameplay tuning.
- `tools/build_level.py`: layout, lamps, patrols, lights and materials. Run it after editing to
  regenerate the scene, `scripts/level.lua`, `materials/` and `textures/`. Don't hand-edit those.
  Its key bindings live in the
  scene the script generates.
- `scripts/raid.lua` (flow, player, camera), `wardens.lua`, `world.lua` (collision, sight, light),
  `story.lua` (text), `ui/hud.rml`.

## Needed locally

`game/assets/` is not in git. The level needs `game/assets/models/player/player.fbx`, its textures
and `game/assets/materials/player/Akai_MAT.anim.rmat`.

## Placeholders and limits

- Everyone, wizard included, is the same model with a different tint. Walls and props are cubes.
- No sound, no sleeping or strike animation (sleepers just tip over).
- Lamp light has no shadows, so the floor behind a pillar can look lit while you count as hidden.
- Walking is blocked by boxes in Lua (`level.lua`), not by the physics engine.
