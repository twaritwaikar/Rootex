# Engine (`rootex/`)

A static library (`Rootex`) linked into both `Game` and `Editor`. See `core/` and `framework/` for their own notes.

## Folders

- `app/` `Application`: startup order, frame loop, save slots, settings JSON. `main/` `main()`, window, splash
- `common/` types and logging (`PRINT`, `WARN`, `ERR`, `PANIC`); `common/types.h` is the precompiled header
- `core/` resources, renderer, audio, animation, input, physics glue, sequencer, events
- `framework/` entities, components, systems, scenes
- `script/` the Lua state and every binding (`interpreter.cpp`), per entity scripts (`script.cpp`)
- `os/` files, threads, timers. `utility/` maths, containers, ImGui helpers
- `assets/` engine's own materials, models, fonts. `vendor/` third party code: don't edit or format it

## Conventions

- Use the engine aliases (`String`, `Vector`, `Ref`, `Ptr`, `HashMap`) from `common/types.h`.
- Singletons are reached with `GetSingleton()`.
- `///` doc comments: API and usage in `.h`, implementation decisions in `.cpp`. Keep them short.
- A game or editor feature that needs C++ from Lua needs a binding in `script/interpreter.cpp`
  (or in `core/sequencer/lua_sequencer.cpp` for the sequencer).

## Pitfalls

- Changing the engine affects both executables: build `Editor` too when you change a public header.
- `common/types.h` and component headers are included widely, so touching them rebuilds most of the tree.
