# Architecture

How the parts fit together. Rules for working on them are in `CLAUDE.md` and the nested `CLAUDE.md`
files; this file only describes. Paths are from the repository root.

## Layers

```
game/stealth/     Lua scripts, scenes, sequences, shaders, UI, Python generators
game/  editor/    two executables (Game, Editor)
rootex/framework  scenes, entities, components, systems
rootex/core       resources, renderer, audio, animation, input, UI backend, sequencer, events
rootex/script     Lua state and bindings (sol2)
rootex/os, common, utility, app, main
rootex/vendor     D3D11 helpers (DirectXTK), Assimp, Bullet, RmlUi, ImGui, OpenAL Soft, Effekseer, Lua, ...
```

`rootex/` builds into the static library `Rootex`, linked by `game/` and `editor/` (`CMakeLists.txt` in each).

## Startup and frame loop

`rootex/main/main.cpp` calls `CreateRootexApplication()`, which each executable defines, then
`Application::run()`.

`rootex/app/application.cpp` reads the settings JSON (`game/game.app.json` or `editor/editor.app.json`),
creates the splash and window, initialises the systems and runs `postInitialize` (`game/startup.lua`).
`game/game_application.cpp` then loads the start scene (or a `*.scene.json` given as an argument), sets up
ImGui, feedback and the optional test script.

Each frame: every active system's `update` in `System::UpdateOrder` (`rootex/framework/system.h`), then
`Application::process`, then deferred events, then present.

| Order | Systems |
| --- | --- |
| Input | InputSystem |
| Update | Script, Physics, Transform, TransformAnimation |
| PostUpdate | Attachment (bones, chains), Trigger, Player |
| Render | Render, Particle |
| PostRender | Vfx, then PostProcess |
| RenderUI, UI | RenderUI, UI (RmlUi) |
| GameRender | GameRender (copy to window), Debug |
| Editor | Editor, Animation |
| Async | Audio, Pause, Light (inactive: called by Render, not updated) |

In the game, `process` runs the test script's `update` and then `Feedback::update` (`game/feedback.cpp`),
which on F9 freezes the game, lets the player crop and annotate the frame and writes
`feedback/<date_time>/`.

## Entities, components, systems

- One `Scene` (`rootex/framework/scene.h`) is one node of a tree and owns one `Entity`
  (`entity.h`). Transforms inherit down the tree.
- Components (`rootex/framework/components/`: `space`, `visual`, `physics`, `audio`, `game`) are stored
  per type in `ComponentSet<T>` arrays (`ecs_factory.h`, `utility/component_array.h`). They are created by
  name from JSON, can depend on each other (`DEPENDS_ON`), and serialise with `getJSON()`.
- Systems (`rootex/framework/systems/`) are singletons that register themselves with an update order and
  iterate over component arrays.

## Scene loading

`*.scene.json` holds a tree of `{ID, name, settings, entity: {components, script}, children}`; a child can
link to another scene file. `SceneLoader` (`rootex/framework/scene_loader.cpp`):

1. preloads the resources in `settings.preloads` through `ResourceLoader` (`rootex/core/resource_loader.h`);
2. at the end of the frame, ends the systems, removes the current scene and builds the new tree
   (`ECSFactory::FillEntity`);
3. calls `setConfig(settings)` on every system (camera, audio listener, input schemes), then `begin`.

## Rendering

`RenderSystem::update` (`rootex/framework/systems/render_system.cpp`), in order:

1. Clear to the fog colour and compute world transforms.
2. Directional shadow map (2048, `core/renderer/shadow_map.*`), if the directional light casts shadows;
   `LightSystem::getDirectionalShadow` fits it to the camera.
3. `renderWorldFx`: shadow maps for the four static point lights nearest a point ahead of the camera
   (four 1024 tiles) and a quarter resolution reflection (scenery culled to the mirrored view, read from its blurry mips)
   mirrored in the floor `y = 0`. Both are switched by
   the camera's `postProcessingDetails` (`isLampShadows`, `isPlanarReflections`).
4. Editor pass (editor only), basic pass (models, sprites, grids, particles, animated models with stencil
   2), decals, debug lines, sky, alpha pass.

Scene colour goes to an off screen target (half float; later passes share two more, `RenderingDevice::getScratchTarget`). `PostProcessSystem` runs the camera's effects
(`core/renderer/post_processor.cpp`: ASSAO, god rays, bloom, FXAA, custom shaders and others), then
`VfxSystem`'s full screen pass; UI is drawn after. Shaders are in `rootex/core/renderer/shaders/`
(`basic_pixel_shader.hlsl` does lighting, shadows and reflection) and are compiled at run time.

Ambient light comes from baked probes (`LightProbeComponent`, `systems/environment_lighting.*`):
`RenderSystem::bakeLightProbes` captures them into `<scene>.probes.json`, and `RenderableComponent` blends
the nearby ones into each object's constant buffer (`docs/engine/rendering.rst`).

Effects: `ParticleSystem` plays Effekseer files; `VfxSystem` draws short lived primitives spawned from Lua
(`RTX.VFX`), advanced by script time so hit-stop works.

## Scripting

One Lua state for the whole process (`rootex/script/interpreter.cpp`), exposing the engine as `RTX` with
`class` from middleclass. An entity's script file returns a class; `rootex/script/script.cpp` instantiates
it and `ScriptSystem` calls `begin`, `enterScene`, `update(entity, ms)` and `destroy` when defined.
Globals persist across scene loads.

## Animation

`AnimatedModelComponent` (`rootex/framework/components/visual/model/animated_model_component.*`) plays
clips of a model (`core/resource_files/animated_model_resource_file.*`, loaded with Assimp) plus extra
files, which are retargeted onto the rig. Skeleton and clips are built into ozz-animation's at load
(`core/animation/`), which measures each gait's stride and foot contacts. A pose is sampled, or blended from
gaits kept in step, smoothed into by inertialization, then adjusted with ozz's IK jobs (orientation and
stride warping, look-at, foot locking, reach). It exposes bone transforms. `BoneAttachmentComponent` hangs weapons on bones and
`PhysicsChainComponent` hangs straps from Bullet bodies; both are updated by `AttachmentSystem`. The game picks clips in
`game/stealth/scripts/locomotion.lua` (moving) and `anim.lua` (one-off clips); details and clip names are in `game/stealth/CHARACTERS.md`.

## Audio

`AudioSystem` (`rootex/framework/systems/audio_system.cpp`) over OpenAL Soft with Master, Music and SFX
buses. `ShortMusicComponent` plays a static buffer (effects), `MusicComponent` a streaming one (loops).
WAV only, memory mapped rather than read in. In the game, `tools/audio_entities.py` puts an "Audio" group of voices and tracks in each scene,
and `battle/sfx.lua` plays them with ducking, cross-fades and the volumes from `scripts/settings.lua`.

## Sequencer

A `*.seq.json` is markers and clips on a timeline. `rootex/core/sequencer/` loads it (`Sequence`), runs
the clock (`SequencePlayer`) and calls Lua handlers per clip type (`RTX.Sequencer`). Format and timing
rules: `docs/engine/sequencer.rst`. The editor's Sequencer dock (`editor/gui/sequencer_dock.cpp`) edits
and previews them. The game registers its clip types in `battle/clips_fight.lua`, `battle/clips_story.lua`
(through `battle/beats.lua`) and `scripts/opening.lua`.

## Editor

`editor/` runs the same engine with ImGui docks (`editor_system.cpp`, `gui/`). Playing in place switches
the gameplay systems on (`EditorApplication::setGameMode`).

## The game

Paths here are under `game/stealth/`.

Flow: `scenes/opening.scene.json` (`scripts/opening.lua`) → `scenes/menu.scene.json` (`scripts/menu.lua`)
→ a chapter scene (`raid`, `study`, `ch3_weak_island`, `ch4_diamond`).

A chapter:

- The root entity runs `scripts/raid.lua`, the director. Child entities with `scripts/actor.lua` register
  themselves in the global `RaidActors`; once all are there the director loads
  `scripts/levels/<scene name>.lua` and starts. States: intro, play, battle, cutscene, ending.
- Exploring: the director moves the player and camera. `scripts/world.lua` does collision, rays from
  the level's boxes; `wardens.lua` patrols, sight and hearing;
  `sprint.lua`, `barks.lua`, `hud.lua` the rest.
- Fighting: `battle/view.lua` stages a fight at a combat hub of the chapter (`battle/arenas.lua`, from the level's "hubs"). `battle/rally_rules.lua` (pure
  Lua, tuned by `rally_data.lua` and `data.lua`) takes time and button presses and returns events, which the view
  turns into camera shots, motion, sequences, and calls to `battle/ui.lua`, `sfx.lua` and `fx/fx.lua`
  (`scripts/modules.lua` loads these three and mutes a broken one).
- A fight's time is the enemy's song: `battle/rally_view.lua` plays it through `RTX.LayeredAudio`, reads the
  presses and draws the lanes; `rally_charts.lua` is what the enemy plays, `rally_stage.lua` shows the blows.
- `scripts/post.lua` drives the grade (`shaders/grade_pixel_shader.hlsl`), `debug.lua` is the F1 panel.
- UI is RmlUi (`ui/*.rml`) on `UIComponent` entities.

Data carried between scenes: the global `RaidProgress` (level, xp) and `RaidSave`, the save slot being
played (`scripts/save.lua`; slots and volumes in `%LOCALAPPDATA%\TheRaid`). `debug_settings.lua` is
ignored by git.

## Generated files

`levels/*.py` → `tools/build_level.py` → scenes, level Lua, materials, textures; other generators make the
menu and opening scenes, art, UI and audio. The table is in `game/stealth/CLAUDE.md`. Downloaded models,
sounds and music live in `game/assets/`, outside git, and the builders use them when present.

## Test tooling

`tools/testing/`: `build.ps1` (queued builds), `run.ps1` (private copy of the game, screenshots),
`slices.py` with `slice_driver.lua` (vertical slices judged on log, goals, frame time and recorded audio),
`movement_test.lua`. Test scripts run inside the game through `RTX_TEST_SCRIPT` and press keys through
`RaidDirector.injected`, `RaidMenu.injected` and the `Feedback` table. Separately, the battle rules have
headless tests (`game/stealth/battle/test_rally.lua`). CI (`.github/workflows/`) builds and checks
formatting on push. It also runs the game's headless
Lua tests (`game/stealth/**/test_*.lua`) with an interpreter built from `rootex/vendor` (`lua-tests.yml`).
