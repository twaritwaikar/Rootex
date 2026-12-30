# CLAUDE.md

Rootex is a C++17 / DirectX 11 game engine (Windows only) with an ImGui editor. This fork also holds a
game built on it in `game/stealth`: a turn-based dungeon crawler with sneaking and timed fights.

## Layout

- `rootex/` engine, `editor/` editor, `game/` game executable and content
- `game/stealth/` the game. Read its `README.md` (and `CHARACTERS.md`) before changing it
- `docs/engine/` engine docs, including `sequencer.rst`
- `tools/testing/` build and run helpers (`README.md` there)

## Build and run

```powershell
tools\testing\build.ps1 -Target Game     # or -Target Editor
tools\testing\run.ps1 -Tag name -OutDir <dir> -Scene game/stealth/scenes/raid.scene.json -Seconds 30 -Shots 10,20
```

- Run `Game.exe` with the repository root as the working directory: `build\game\Release\Game.exe`.
- `run.ps1` starts a private copy of the game, screenshots its window and stops only that process.
- Don't edit headers while a build is running. Stale objects have caused crashes; a clean rebuild fixed them.
- Environment variables for testing: `RTX_TEST_SCRIPT`, `RTX_NO_SAVE`, `RTX_SEQUENCE`, `RTX_CINEMATIC`,
  `RTX_MENU`, `RTX_WINDOW`.

## Generated files

Edit the generator, not its output.

- `game/stealth/tools/build_level.py` writes the level scenes from `levels/*.py`
- `build_menu.py` and `build_opening.py` write the menu and cinematic scenes (run after `build_level.py`)
- `gen_textures.py`, `gen_weapons.py`, `gen_opening_art.py` write art; `ui/build.py` writes UI files
- Files in `game/stealth/sequences/` are tuned by hand or in the editor; don't regenerate them

## Assets

- `game/assets/` is ignored by git and stays on the local machine: downloaded models, sounds and music.
  Never commit them; some licences forbid redistribution.
- Scene builders use a local track or sample when present and fall back to the committed audio.
- Credits for downloaded samples: `game/stealth/audio/CREDITS.md`.
- OpenAL loading here needs 8 or 16 bit PCM WAV.

## Game style

- Black, textured collage look with iron and chain motifs. At most three accent colors; bright ones only
  where the player's attention is needed. Idle UI should not keep moving.
- Intense and sometimes serious, never cute. Combat uses the over-the-shoulder camera.

## Git

- `origin` is the fork; `upstream` is `sdslabs/Rootex`. Open pull requests against the fork's `main` only.
- Parallel work goes in separate worktrees, each on its own branch.
- Don't commit the window size the game saves into `game/game.app.json`.
- C++ style follows `.clang-format`.
