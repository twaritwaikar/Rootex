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

- The game's cursor is the engine's "mouseless" mode (`Window::SetMouseless`): no cursor and no mouse messages
  until something asks with `Window::SetMouseShown`. `stealth/scripts/mouse.lua` asks, each frame, for one of
  held (`SetMouseCaptured`), shown and kept in the window (`SetMouseConfined`) or shown and free; feedback
  restores what it found. Every screen which can be chosen from takes the mouse: give new ones `hit`
  attributes, read `Mouse.clicked`/`hovered` in the director (hover only on movement), and put
  `pointer-events: none` on the body of any overlay document, or it covers the others. The parry click is
  `Window::WasMouseClicked`, seen only while held. With `RTX_NO_FOCUS` the real mouse is ignored and only the
  `Inject*` functions stand in for it.

## Game style

- Black, textured collage look with iron and chain motifs. At most three accent colors; bright ones only
  where the player's attention is needed. Idle UI should not keep moving.
- Intense and sometimes serious, never cute. Combat uses the over-the-shoulder camera.
