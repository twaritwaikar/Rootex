# Testing the game in parallel

Run from the repo root. Several agents can use these at the same time.

    powershell -NoProfile -ExecutionPolicy Bypass -File tools/testing/build.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File tools/testing/run.ps1 -Tag NAME -OutDir DIR -Scene game/stealth/scenes/study.scene.json -Shots 8,14

- `build.ps1` queues behind other builds. `-Target`, `-Config` are optional.
- `run.ps1` runs a copy of the built Game.exe, so builds are never locked. Give each agent its own `-Tag`.
- Writes `DIR/NAME-8s.png`, `NAME.log`, `NAME.err.log`. Exit code 1 means a crash, dialog or failed capture.
- `-Shots` are seconds after launch (allow about 8 for loading). `-Seconds` sets the run length.
- Runs are silent (`ALSOFT_DRIVERS=null`) unless you set that variable yourself.
- Windows tile 2x2 on the screen with the Claude app and do not take focus.
- `-Full` uses the whole screen and looks exactly like a normal launch. Use it to judge UI layout.
- `-TestScript file.lua` drives the game: its `update(deltaMilliseconds)` runs every frame, and it can
  read and call Lua globals or send events with `RTX.Call`. Don't send desktop input.

The game itself reads `RTX_TEST_SCRIPT`, `RTX_NO_SAVE=1`, `RTX_NO_FOCUS=1`, `RTX_WINDOW=x,y,w,h`
(physical pixels) and `RTX_DPI_AWARE=1`. Save slots in AppData are still shared between runs.
