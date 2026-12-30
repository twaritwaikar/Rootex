# Editor (`editor/`)

A second executable over the engine: ImGui docks around the running scene. Settings: `editor.app.json`.
Build with `tools\testing\build.ps1 -Target Editor` (it depends on `Game`).

## Key files

- `editor_application.*`: startup; `setGameMode` switches physics, audio, script and player systems on to play in place
- `editor_system.*`: draws the menu bar and the docks, export
- `gui/`: one dock or viewer per file; `sequencer_dock.*` edits `*.seq.json` and previews them
- `preview/sequence_preview.lua`: run by the sequencer dock to take a level to the chosen moment through
  `RaidDirector.injected`
- `remote_input.*`: drive the editor from a command file named by `RTX_UI_REMOTE` (commands listed in
  `remote_input.h`). Use it to test the editor without touching the user's mouse or keyboard

## Pitfalls

- F9 feedback is not available in the editor (it lives in the game executable).
- The preview script and `RTX_SEQUENCE` handling tie the editor to the stealth game's scripts: renaming
  director fields there can break the dock.
- `RTX_SEQUENCE` (and `RTX_SEQUENCE_SAVE`, to write the file out again) also opens a file in the dock at startup.
