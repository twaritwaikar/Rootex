Rendering
=========

Rootex uses DirectX 11 to render graphics.

Rendering in Rootex has been implemented with special attention so that it behaves properly with our ECS architecture. The :ref:`Class RenderSystem` uses the :ref:`Class RenderableComponent` to share common funcitonalities across different components which add to the visuals of the scene.

The :ref:`Class RenderSystem` uses the owning :ref:`Class Scene` of the renderable component to recursively traverse the object hierarchy, starting from the root entity (which is persistent across levels). Every time the render system recognizes a parent, before processing its children, the render system takes note of the transform (a representation of position, rotation and scale all at once) of the parent and appends it to the transformation stack. The transformation stack is an implementation for inheriting transforms from the parent entity of a child entity, used while performing a Depth-First-Search on the component hierarchy established by hierarchy component instances.

The transformation stack of UI components is kept separate from the transformation stack of 3D world visual components.

Once all transformations are updated, :ref:`Class RenderSystem` loops over all the renderable components and does the rendering required to show them.

Rootex also performs sky, fog and related rendering effects and post processing effects.

Environment lighting
--------------------

Light from the surroundings comes from probes baked per scene. Give an entity a ``LightProbeComponent``
(and a transform) wherever the light should be captured, then bake with *Scene > Bake Light Probes* in the
editor, ``RTX.BakeLightProbes()`` from Lua, or by running with ``RTX_BAKE_PROBES=1``, which bakes whenever
a scene is opened.

Each probe renders a small cube map of the scene: models in the basic pass which neither are, nor hang
below, a scripted entity, a bone attachment or a physics chain, together with the sky, the directional
light and the static point lights. Moving lights, shadow maps, reflections and fog are left out. The
capture is stored as nine spherical harmonic coefficients in ``<name>.probes.json`` beside
``<name>.scene.json``, and loaded with the scene.

While drawing, every object gets the blend of the probes around it (nearer ones count for much more),
which replaces most of the directional light's flat ambient colour. The captured light is scaled so that
its average matches that colour: probes change where light comes from and its hue, not the overall
exposure. ``RTX.SetEnvironmentLighting(false)`` turns it off and ``RTX.SetEnvironmentStrength(x)`` scales
it. Probes hold diffuse light only; there is no prefiltered specular map.
