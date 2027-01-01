# Rootex

Rootex is a C++17 / DirectX 11 game engine (Windows only) with an ImGui editor. This fork also holds a
game built on it in `game/stealth`: a dungeon crawler with sneaking and fights parried to the music.

## What to read, and when

This file holds the rules that apply everywhere. Read the rest only when the task needs it.

| Read | When |
| --- | --- |
| [`ARCHITECTURE.md`](ARCHITECTURE.md) | You need to know how parts fit: frame loop, ECS, scenes, rendering, scripting, animation, audio, sequencer, game data flow. Before a change that crosses folders |
| [`rootex/CLAUDE.md`](rootex/CLAUDE.md) | Changing engine C++ |
| [`rootex/core/CLAUDE.md`](rootex/core/CLAUDE.md) | Renderer, shaders, resources, audio, sequencer, animation clips, UI backend |
| [`rootex/framework/CLAUDE.md`](rootex/framework/CLAUDE.md) | Components, systems, scenes, entities |
| [`editor/CLAUDE.md`](editor/CLAUDE.md) | The editor |
| [`game/CLAUDE.md`](game/CLAUDE.md) | The game executable, feedback capture (F9), anything the player sees (visual style) |
| [`game/stealth/CLAUDE.md`](game/stealth/CLAUDE.md) | The stealth game: scripts, levels, art, sound, generators. Also read its `README.md` (and `CHARACTERS.md`) before changing it |
| [`tools/testing/CLAUDE.md`](tools/testing/CLAUDE.md) | Building, running or testing |
| [`docs/README.md`](docs/README.md) | Writing doc comments or the hosted docs (`docs/engine/`) |

## Layout

- `rootex/` engine, `editor/` editor, `game/` game executable and content
- `game/stealth/` the game
- `docs/` engine docs, `tools/` audio generators and test helpers

## Build and run

```powershell
tools\testing\build.ps1 -Target Game     # or -Target Editor
tools\testing\run.ps1 -Tag name -OutDir <dir> -Scene game/stealth/scenes/raid.scene.json -Seconds 30 -Shots 10,20
```

- Run `Game.exe` with the repository root as the working directory: `build\game\Release\Game.exe`.
  All resource paths are relative to the root.
- Don't edit headers while a build is running. Stale objects have caused crashes; a clean rebuild fixed them.
- CMake collects sources by glob. After adding or removing a `.cpp` or `.h`, configure again
  (`cmake -S . -B build`); `build.ps1` only configures when `build/` has no cache.

## Always

- Edit the generator, not its output. The game's scenes, level Lua, materials and art are generated
  (list in `game/stealth/CLAUDE.md`).
- `game/assets/` is ignored by git and stays on the local machine (downloaded models, sounds, music).
  Never commit it; some licences forbid redistribution. A new worktree doesn't have it.
- Don't commit the window size the game saves into `game/game.app.json`.

## Git

- `origin` is the fork; `upstream` is `sdslabs/Rootex`. Open pull requests against the fork's `main` only.
- Parallel work goes in separate worktrees, each on its own branch.
- C++ style follows `.clang-format`. CI (`.github/workflows/`) checks it with clang-format 11 on all `.cpp`
  and `.h` outside `rootex/vendor`, and builds with Visual Studio 2022.
