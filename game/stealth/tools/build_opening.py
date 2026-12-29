"""Writes scenes/opening.scene.json, the opening cinematic's scene.

Run from anywhere: python game/stealth/tools/build_opening.py (after build_level.py, if local music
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

ids = iter(range(900001, 910000))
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

ctx = types.SimpleNamespace(next_id=lambda: next(ids), level={"id": "opening"})
children = [camera] + audio["entities"](ctx)
children.append(scene("OpeningUI", {"TransformComponent": transform(),
                                    "UIComponent": {"filePath": "game/stealth/ui/opening.rml"}}))
root = scene("opening", {"TransformComponent": transform()}, children, "game/stealth/scripts/opening.lua")
root["sceneFile"] = "game/stealth/scenes/opening.scene.json"
root["settings"].update({
    "camera": camera["ID"],
    "startScheme": "Cine",
    "inputSchemes": {"Cine": {"active": True, "floats": [], "bools": [
        # gainput keys: Escape and Return
        {"device": 1, "button": 0, "inputEvent": "CineEscape"},
        {"device": 1, "button": 127, "inputEvent": "CineConfirm"},
    ]}},
})
with open(os.path.join(STEALTH, "scenes", "opening.scene.json"), "w", newline="\n") as f:
    json.dump(root, f, indent=1)
