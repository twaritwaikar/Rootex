# Core (`rootex/core/`)

Services that don't depend on particular components. The systems in `framework/systems/` drive them.

## Key files

- `resource_loader.*`, `resource_file.*`, `resource_files/`: one cached class per asset type
- `renderer/`: `rendering_device.*` (all D3D11 access), `renderer.*`, `shader.*`, `shadow_map.*`
  (directional map, lamp maps, floor reflection), `post_processor.*`, `shaders/`,
  `frame_profiler.*` (per frame CPU and GPU times with `RTX_PERF=<file>`; add a `FrameProfiler::Zone` to
  time a new pass; `tools/testing/perf.py` reports and exports it)
- `animation/`, `audio/` (OpenAL), `input/` (gainput), `physics/` (Bullet glue), `ui/` (RmlUi backend)
- `sequencer/`: `sequence.*` (file data), `sequence_player.*` (clock), `lua_sequencer.cpp` (bindings).
  Format and timing rules: `docs/engine/sequencer.rst`; keep it in step with the code
- `event.*`, `event_manager.*`: events by name, immediate or deferred to the end of the frame

## Pitfalls

- In the UI, text whose colour has alpha 254 is drawn burning, and images of `rtx_fire.png` as flames
  (`ui/custom_render_interface.cpp`, `renderer/shaders/ui_fire_*.hlsl`, which read the colour as settings).
- `GraphicsSettings` (`renderer/post_processor.h`) lays the player's choices over a camera's post processing.
  The renderer reads `CameraComponent::getRenderedPostProcessingDetails()`; scripts and the editor read and
  write the scene's own details.
- Shader register slots are shared between C++ and HLSL through
  `renderer/shaders/register_locations_vertex_shader.h` and `register_locations_pixel_shader.h`.
  Lamp and warden light limits live there too; `game/stealth/tools/build_level.py` mirrors them.
- A constant buffer struct in C++ must match its `cbuffer` in HLSL (for example `WorldFxPSCB` in
  `framework/systems/render_system.cpp` and `basic_pixel_shader.hlsl`).
- Shaders are compiled from source at run time (`Shader` uses `D3DCompileFromFile`), so a shader error
  shows when the game runs, not when it builds.
- Loading an animated model can write files: a missing `.anim.rmat` is created under
  `game/assets/materials/<model>/`. Textures embedded in FBX files are not read.
- Music in layers (stems) goes through `audio/layered_audio.h` (`RTX.LayeredAudio`): it mixes into one
  source, so layers stay sample exact. Separate sources started together drift. No limiter: keep the summed
  gains under full scale.
- Audio files must be 8 or 16 bit PCM WAV. They are memory mapped, so a loaded one cannot be overwritten
  while the game or editor has it.
- Screen sized render targets are what runs the game out of memory at high resolutions. A full screen pass
  draws into `RenderingDevice::getScratchTarget`, not a target of its own.
