"""The debug panel's entity. build_level.py adds entities(ctx) to every level root.

scripts/debug.lua finds it by its name among the root's children.
"""


def entities(ctx):
    return [ctx.scene("DebugUI", {
        "TransformComponent": ctx.transform(),
        "UIComponent": {"filePath": "game/stealth/ui/debug.rml"},
    })]
