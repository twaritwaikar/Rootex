---
name: play-game
description: Open the stealth game so the user can play it. Use when asked to run, open, launch or play the game.
---

# Open the game

Run from the repository root:

```powershell
Start-Process "$PWD\build\game\Release\Game.exe" -WorkingDirectory "$PWD"
```

- The working directory must be the repository root; resource paths are relative to it.
- This is a normal launch for the user: don't set `RTX_*` or `ALSOFT_DRIVERS`, and don't use `tools/testing/run.ps1`
  (it runs muted, never saves and closes itself).
- If `Game.exe` is missing, or C++ changed since it was built, build first: `tools\testing\build.ps1 -Target Game`
  (configure again with `cmake -S . -B build` if source files were added or removed).
- If the game is already running, say so instead of starting a second copy.
- Leave the game running. F9 sends feedback, saved under `feedback/`; F1 opens the debug panel.
