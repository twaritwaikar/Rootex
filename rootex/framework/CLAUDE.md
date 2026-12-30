# Framework (`rootex/framework/`)

The ECS and scene graph. A `Scene` is a node of a tree and owns exactly one `Entity`; an entity holds at
most one component of each type and optionally a Lua script.

## Key files

- `entity.*`, `component.*` (`COMPONENT`, `DEPENDS_ON`, `DECLARE_COMPONENT` macros), `system.*`
- `scene.*`, `scene_loader.*`: `*.scene.json` to tree and back
- `ecs_factory.*`: component storage and creation by name
- `components/` by area, `systems/` one per concern

## Adding a component

1. Add it to `components/component_ids.h` (at the end).
2. In the header: `COMPONENT(Type, Category::...)` and `DECLARE_COMPONENT(Type)`; `DEFINE_COMPONENT(Type)` in the `.cpp`.
3. Register it with `ASSIGN_COMPONENT_SET` in `ecs_factory.cpp`.
4. Read it from JSON in the constructor and write every field back in `getJSON()`, or the editor drops it on save.
5. For Lua, add a usertype and an `Entity` property in `rootex/script/interpreter.cpp`.

## Pitfalls

- A system's `UpdateOrder` is when it runs in the frame; within one order, the one constructed first runs
  first (see `rootex/app/application.cpp`). `AnimationSystem` uses `Animation`: after scripts and transforms,
  before bone attachments and rendering, so foot planting and weapons see this frame's pose.
- `SceneLoader::loadScene` is deferred to the end of the frame; don't expect the new tree straight away.
- The Lua state outlives scenes: globals set by scripts are still there in the next level.
