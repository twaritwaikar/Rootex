# Game executable (`game/`)

The C++ here is thin; the game itself is Lua and data in `stealth/` (see `stealth/CLAUDE.md`).

## Key files

- `game_application.*`: entry, start scene (a `*.scene.json` argument overrides `startScene`), test script hook
- `game.app.json`: window, start scene, system settings; `startup.lua` runs after systems start
- `feedback.*`: F9 feedback. Saves `feedback/<date_time>/screenshot.png` and `feedback.md` at the repo root
  (ignored by git). The state written there comes from `stealth/scripts/feedback_state.lua`
- `systems/game_render_system.*` copies the finished frame to the window; `systems/debug_system.*` sets
  up ImGui (which feedback needs) and has an inactive scene inspector

## Pitfalls

- `Feedback::update()` must stay last in `GameApplication::process`, so the screenshot is of the finished frame.

- The mouse turns the exploring camera, and its left button parries in a fight (`Window::WasMouseClicked`, only
  while captured). The game is otherwise mouseless (`Window::SetMouseless`): no cursor
  and no mouse messages, except while something asks with `Window::SetMouseShown` (feedback, the debug panel).
  `Raid:holdMouse` captures the mouse (`Window::SetMouseCaptured`, raw movement) while exploring, fighting and
  talking, so a stray click can't take the focus; only exploring reads it. Don't add other clicking, hovering or mouse buttons. With `RTX_NO_FOCUS` the real cursor is never touched
  and only `Window::InjectMouseDelta` and `InjectMouseClick` stand in for it.

## Game style

- Black, textured collage look with iron and chain motifs. At most three accent colors; bright ones only
  where the player's attention is needed. Idle UI should not keep moving.
- Intense and sometimes serious, never cute. Combat uses the over-the-shoulder camera.
