"""The combat effects' particle emitter. build_level.py adds entities(ctx) to every level root.

fx/fx.lua finds it by name among the root's children and drives it from Lua.
"""


def entities(ctx):
    emitter = ctx.scene("FxParticles", {
        "TransformComponent": ctx.transform(),
        "CPUParticlesComponent": {
            "scripted": True,
            "poolSize": 2500,
            "resFile": "rootex/assets/square.obj",
            "castShadows": False,
        },
    })
    return [emitter]
