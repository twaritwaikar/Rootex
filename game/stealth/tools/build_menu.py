"""Writes scenes/menu.scene.json, the start menu's scene.

Run from anywhere: python game/stealth/tools/build_menu.py (after build_level.py, if local music
or sounds changed). The camera is borrowed from the raid scene, with its effects turned off.
"""
import copy
import json
import os
import runpy
import types

TOOLS = os.path.dirname(os.path.abspath(__file__))
STEALTH = os.path.dirname(TOOLS)
audio = runpy.run_path(os.path.join(TOOLS, "audio_entities.py"))

ids = iter(range(910001, 920000))
settings = {"camera": 1, "listener": 1, "inputSchemes": {}, "preloads": [], "startScheme": ""}


def scene(name, components, children=None, script=None):
    entity = {"components": components}
    if script:
        entity["script"] = {"path": script, "overrides": {}}
    return {"ID": next(ids), "name": name, "importStyle": 0, "sceneFile": "", "pause": True,
            "settings": copy.deepcopy(settings), "entity": entity, "children": children or []}


def transform():
    return {"position": {"x": 0, "y": 0, "z": 0}, "rotation": {"x": 0, "y": 0, "z": 0, "w": 1},
            "scale": {"x": 1, "y": 1, "z": 1}}


def find(node, name):
    if node["name"] == name:
        return node
    for child in node["children"]:
        found = find(child, name)
        if found:
            return found


with open(os.path.join(STEALTH, "scenes", "raid.scene.json")) as f:
    components = find(json.load(f), "Camera")["entity"]["components"]
details = components["CameraComponent"]["postProcessingDetails"]
for key in ("isPostProcessing", "isBloom", "isFXAA"):
    details[key] = False
details["customPostProcessing"] = {}
camera = scene("Camera", components)

ctx = types.SimpleNamespace(next_id=lambda: next(ids), level={"id": "menu"})
children = [camera] + audio["entities"](ctx)
# The menu's own sounds; levels don't carry them
for name, volume in (("chain", 0.85), ("iron", 0.9)):
    for i in (1, 2):
        children[1]["children"].append(scene("Sfx_%s_%d" % (name, i), {
            "TransformComponent": transform(),
            "ShortMusicComponent": {"audio": "game/stealth/audio/%s_1.wav" % name, "volume": volume,
                                    "isLooping": False, "isAttenuated": False, "playOnStart": False, "bus": "SFX"},
        }))
children.append(scene("MenuUI", {"TransformComponent": transform(),
                                    "UIComponent": {"filePath": "game/stealth/ui/menu.rml"}}))
root = scene("menu", {"TransformComponent": transform()}, children, "game/stealth/scripts/menu.lua")
root["sceneFile"] = "game/stealth/scenes/menu.scene.json"
root["settings"].update({
    "camera": camera["ID"],
    "startScheme": "Menu",
    # gainput key codes
    "inputSchemes": {"Menu": {"active": True, "floats": [], "bools": [
        {"device": 1, "button": button, "inputEvent": event} for event, button in (
            ("MenuUp", 99),
            ("MenuDown", 100),
            ("MenuLeft", 97),
            ("MenuRight", 98),
            ("MenuW", 87),
            ("MenuS", 83),
            ("MenuA", 65),
            ("MenuD", 68),
            ("MenuConfirm", 127),
            ("MenuSpace", 32),
            ("MenuBack", 0),
        )
    ]}},
})
with open(os.path.join(STEALTH, "scenes", "menu.scene.json"), "w", newline="\n") as f:
    json.dump(root, f, indent=1)
