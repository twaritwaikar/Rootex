"""The battle HUD's entity. build_level.py adds entities(ctx) to every level root.

ctx needs next_id(), returning a scene ID not used elsewhere in the level. battle/ui.lua finds the
entity by its name among the root's children.
"""


def entities(ctx):
    identity = {
        "position": {"x": 0, "y": 0, "z": 0},
        "rotation": {"x": 0, "y": 0, "z": 0, "w": 1},
        "scale": {"x": 1, "y": 1, "z": 1},
    }
    next_id = ctx["next_id"] if isinstance(ctx, dict) else ctx.next_id
    return [{
        "ID": next_id(),
        "name": "BattleUI",
        "importStyle": 0,
        "sceneFile": "",
        "pause": True,
        "settings": {"camera": 1, "listener": 1, "inputSchemes": {}, "preloads": [], "startScheme": ""},
        "entity": {"components": {
            "TransformComponent": identity,
            "UIComponent": {"filePath": "game/stealth/ui/battle.rml"},
        }},
        "children": [],
    }]
