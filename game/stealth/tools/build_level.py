"""Regenerates every chapter from levels/*.py: a scene, its Lua data, materials and the shared textures.

Run from anywhere: python game/stealth/tools/build_level.py
Uses only the standard library.
"""
import glob
import types
import json
import math
import os
import random
import runpy
import struct
import zlib

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
BASE = "game/stealth"
LEVELS = BASE + "/levels"
SCRIPTS = BASE + "/scripts"
MATERIALS = BASE + "/materials"
TEXTURES = BASE + "/textures"

PLAYER_FBX = "game/assets/models/player/player.fbx"
PLAYER_MATERIAL = "game/assets/materials/player/Akai_MAT.anim.rmat"
PLAYER_TEXTURES = "game/assets/models/player/textures/"
CUBE = "rootex/assets/cube.obj"
CUBE_MATERIAL = "rootex/assets/materials/default.basic.rmat"
MODEL_SCALE = 0.9
BOSS_SCALE = 1.3
ANIMATIONS = "game/assets/models/player/animations"

# Clip name -> pattern of the file which provides it (game/assets/models/player/animations).
# The first file in name order wins. Missing clips fall back, see scripts/anim.lua.
CLIP_PATTERNS = {
    "sneak": r"sneak",
    "crouch": r"crouch.*idle",
    "breathe": r"breathing",
    "look": r"looking",
    "fall": r"death|knock.?down|falling",
    "sleep": r"sleep",
    "attack": r"^(?!heavy).*(slash|attack|punch|kick|melee|stab)",
    "heavy": r"heavy",
    "stance": r"battle.?idle",
    "assassinate": r"assassin",
    "cast": r"cast|spell|magic",
    "hit": r"hit|react|impact",
    "dodge": r"dodge|roll|evade",
    "parry": r"parry|block|deflect",
}

# Who stands for the chapter's boss: the tint of their model
BOSS_TINTS = {"waking_ward": (1.2, 3.2, 3.8), "ysolde": (3.2, 2.1, 3.5), "tamsin": (3.3, 2.8, 1.5),
              "balthazar": (3.6, 0.8, 0.8)}
BOSSES = {1: "waking_ward", 2: "ysolde", 3: "tamsin", 4: "balthazar"}


def find_clips():
    import re
    clips = {}
    for path in sorted(glob.glob(os.path.join(ROOT, ANIMATIONS, "*.fbx"))):
        stem = os.path.basename(path)[:-4].lower()
        for clip, pattern in CLIP_PATTERNS.items():
            if clip not in clips and re.search(pattern, stem):
                clips[clip] = "%s/%s" % (ANIMATIONS, os.path.basename(path))
    return clips


CLIPS = find_clips()

# The engine's limits (register_locations_pixel_shader.h)
MAX_LAMPS = 16
MAX_WARDENS = 8

# Tint of the character the player meets at the goal, by who speaks first
NPC_TINTS = {"Ysolde": (0.9, 0.65, 1.0), "Tamsin": (0.95, 0.8, 0.45), "Balthazar": (1.0, 0.25, 0.25)}


# ---------------------------------------------------------------- helpers
def v3(x, y, z):
    return {"x": round(x, 5), "y": round(y, 5), "z": round(z, 5)}


def color(r, g, b, a=1.0):
    return {"r": r, "g": g, "b": b, "a": a}


def quat(yaw=0.0, pitch=0.0):
    """Same as DirectX CreateFromYawPitchRoll(yaw, pitch, 0)."""
    sy, cy = math.sin(yaw / 2), math.cos(yaw / 2)
    sp, cp = math.sin(pitch / 2), math.cos(pitch / 2)
    return {"x": cy * sp, "y": sy * cp, "z": -sy * sp, "w": cy * cp}


def yaw_to(dx, dz):
    """Yaw at which local -Z (camera, lights and the character model) faces (dx, dz)."""
    return math.atan2(-dx, -dz)


def transform(pos=(0, 0, 0), yaw=0.0, pitch=0.0, scale=(1, 1, 1)):
    return {"position": v3(*pos), "rotation": quat(yaw, pitch), "scale": v3(*scale)}


class Ids:
    next = 2

    @classmethod
    def take(cls):
        cls.next += 1
        return cls.next - 1


def scene(name, components, children=None, script=None, scene_id=None):
    entity = {"components": components}
    if script:
        entity["script"] = {"path": script, "overrides": {}}
    return {
        "ID": scene_id if scene_id is not None else Ids.take(),
        "name": name,
        "importStyle": 0,
        "sceneFile": "",
        "pause": True,
        "settings": {"camera": 1, "listener": 1, "inputSchemes": {}, "preloads": [], "startScheme": ""},
        "entity": entity,
        "children": children or [],
    }


LAMP_IDS = []


def cube(name, pos, size, material, yaw=0.0, solid=False, shadows=True, extra=None):
    components = {
        "TransformComponent": transform(pos, yaw, 0.0, size),
        "ModelComponent": {
            "resFile": CUBE,
            "materialOverrides": {CUBE_MATERIAL: "%s/%s.basic.rmat" % (MATERIALS, material)},
            "castShadows": shadows,
            "affectingStaticLights": LAMP_IDS,
        },
    }
    if solid:
        components["BoxColliderComponent"] = {
            "dimensions": v3(size[0] / 2, size[1] / 2, size[2] / 2),
            "isMoveable": False,
            "isKinematic": False,
            "gravity": v3(0, 0, 0),
            "material": 2,
        }
    if extra:
        components.update(extra)
    return scene(name, components)


def character(name, material):
    components = {
        "TransformComponent": transform(scale=(MODEL_SCALE,) * 3),
        "AnimatedModelComponent": {
            "resFile": PLAYER_FBX,
            "materialOverrides": {PLAYER_MATERIAL: material},
            "currentAnimationName": "Armature|idle",
            "animationMode": 1,
            "isPlayOnStart": True,
            "speedMultiplier": 1.0,
            "rootExclusion": 0,
            "affectingStaticLights": LAMP_IDS,
            "isVisible": True,
            "extraAnimations": CLIPS,
        },
    }
    return scene(name, components)


def actor(name, pos, yaw, children=None, extra=None):
    components = {"TransformComponent": transform(pos, yaw)}
    if extra:
        components.update(extra)
    return scene(name, components, children, script=SCRIPTS + "/actor.lua")


# ---------------------------------------------------------------- obstacles and checks
def lamps_of(level):
    """Lamps which count for visibility. The ward stone glows like one."""
    lamps = [(x, y, z, reach) for x, y, z, reach, _ in level["lamps"]]
    if "wardstone" in level:
        x, z = level["wardstone"]
        lamps.append((x, 1.6, z + 0.6, 4.0))
    return lamps


def obstacles(level):
    """Axis aligned boxes (x, z, half x, half z) which block walking."""
    boxes = [(x, z, hx, hz) for x, z, hx, hz, _ in level["walls"]]
    boxes += [(x, z, 0.7, 0.7) for x, z in level["pillars"]]
    boxes += [(x, z, 0.15, 0.15) for x, _, z, _, _ in level["lamps"]]
    if "wardstone" in level:
        boxes.append((level["wardstone"][0], level["wardstone"][1], 0.4, 0.3))
    return boxes


def blocked(boxes, x, z, radius):
    for bx, bz, hx, hz in boxes:
        dx = max(abs(x - bx) - hx, 0)
        dz = max(abs(z - bz) - hz, 0)
        if dx * dx + dz * dz < radius * radius:
            return True
    return False


def clear_line(boxes, a, b, radius=0.1):
    steps = int(math.hypot(b[0] - a[0], b[1] - a[1]) * 10) + 1
    return not any(blocked(boxes, a[0] + (b[0] - a[0]) * s / steps, a[1] + (b[1] - a[1]) * s / steps, radius)
                   for s in range(steps + 1))


def reachable(level):
    boxes = obstacles(level)
    step = 0.25
    gx, gz, radius = level["goal"]
    first = tuple(round(v / step) for v in level["start"])
    seen, queue = {first}, [first]
    for i, j in queue:
        if math.hypot(i * step - gx, j * step - gz) < radius:
            return True
        for cell in ((i + 1, j), (i - 1, j), (i, j + 1), (i, j - 1)):
            if cell not in seen and not blocked(boxes, cell[0] * step, cell[1] * step, 0.35):
                seen.add(cell)
                queue.append(cell)
    return False


def check_level(level):
    boxes = obstacles(level)
    name = level["id"]
    assert len(lamps_of(level)) <= MAX_LAMPS, "%s: too many lamps" % name
    assert len(level["patrols"]) <= MAX_WARDENS, "%s: too many wardens" % name
    for path in level["patrols"]:
        for i, a in enumerate(path):
            assert clear_line(boxes, a, path[(i + 1) % len(path)], 0.45), "%s: patrol crosses an obstacle near %s" % (name, a)
    assert not blocked(boxes, *level["start"], 0.5), "%s: player starts inside an obstacle" % name
    assert reachable(level), "%s: the goal cannot be reached" % name
    nodes = level["dialogue"]
    for node in nodes.values():
        for target in [node.get("next")] + [c["next"] for c in node.get("choices", [])]:
            assert target is None or target in nodes, "%s: dialogue points at missing node %s" % (name, target)


def cutscene(level):
    """Where the character at the goal, the player and the camera stand for the closing dialogue."""
    if "cutscene" in level:
        return level["cutscene"]
    boxes = obstacles(level)
    # What the camera can't see past: anything taller than a bench
    tall = [(x, z, hx, hz) for x, z, hx, hz, h in level["walls"] if h > 1.5]
    tall += [(x, z, 0.7, 0.7) for x, z in level["pillars"]]
    gx, gz, _ = level["goal"]
    for npc_x, npc_z in [(x, z) for x in (0, 0.9, -0.9) for z in (-0.9, -0.6, -1.2, 0, 0.6)]:
        for gap in (2.1, 1.8, 1.5):
            for side, back in ((3.6, 3.7), (-3.6, 3.7), (3.0, 3.0), (-3.0, 3.0), (2.2, 3.6), (-2.2, 3.6)):
                npc = (round(gx + npc_x, 2), round(gz + npc_z, 2))
                player = (npc[0], round(npc[1] + gap, 2))
                camera = (round(npc[0] + side, 2), round(npc[1] + back, 2))
                if (not blocked(boxes, *npc, 0.35) and not blocked(boxes, *player, 0.35)
                        and not blocked(boxes, *camera, 0.3)
                        and clear_line(tall, camera, npc) and clear_line(tall, camera, player)):
                    return {"npc": npc, "player": player, "camera": camera}
    raise AssertionError("%s: no room for the closing dialogue; give it a \"cutscene\" entry" % level["id"])


# ---------------------------------------------------------------- scene
def build_scene(level):
    name = level["id"]
    scene_path = scene_path_of(level)
    ambience = level["ambience"]
    stage = cutscene(level)
    materials = "%s/%s_" % (MATERIALS, name)
    Ids.next = 2
    LAMP_IDS.clear()
    LAMP_IDS.extend(Ids.take() for _ in level["lamps"])
    children = []

    for number, (lamp_id, (x, y, z, reach, rgb)) in enumerate(zip(LAMP_IDS, level["lamps"]), 1):
        lamp = "Lamp%d" % number
        children.append(scene(lamp, {
            "TransformComponent": transform((x, y, z)),
            "StaticPointLightComponent": {
                "diffuseColor": color(*rgb),
                "ambientColor": color(*(round(c * 0.1, 3) for c in rgb)),
                "diffuseIntensity": 3.5,
                "attConst": 0.5,
                "attLin": 0.3,
                "attQuad": 0.12,
                "range": reach,
            },
        }, scene_id=lamp_id))
        children.append(cube(lamp + "Post", (x, (y - 0.3) / 2, z), (0.14, y - 0.3, 0.14), "iron"))
        children.append(cube(lamp + "Glass", (x, y, z), (0.3, 0.4, 0.3), glass_name(rgb), shadows=False))

    half_x = max(abs(x) + hx for x, _, hx, _, _ in level["walls"])
    half_z = max(abs(z) + hz for _, z, _, hz, _ in level["walls"])
    children.append(cube("Floor", (0, -0.1, 0), (2 * half_x, 0.2, 2 * half_z), name + "_floor", shadows=False))
    for i, (x, z, hx, hz, height) in enumerate(level["walls"]):
        children.append(cube("Wall%d" % (i + 1), (x, height / 2, z), (2 * hx, height, 2 * hz), name + "_wall", solid=True))
    for i, (x, z) in enumerate(level["pillars"]):
        children.append(cube("Pillar%d" % (i + 1), (x, 1.5, z), (1.4, 3.0, 1.4), name + "_pillar", solid=True))

    if "door" in level:
        x, z = level["door"]
        children.append(cube("StudyDoor", (x, 1.6, z), (2.8, 3.2, 0.15), "door"))
    if "wardstone" in level:
        x, z = level["wardstone"]
        children.append(cube("WardStone", (x, 0.6, z), (0.8, 1.2, 0.6), "wardstone", solid=True, shadows=False))
        children.append(point_light("WardGlow", (x, 1.6, z + 0.6), (0.35, 0.85, 1.0), 1.6, 4.0))
    if "diamond" in name:
        x, z, _ = level["goal"]
        children.append(cube("Diamond", (x, 1.45, z), (0.55, 0.55, 0.55), "wardstone", yaw=math.pi / 4, shadows=False))
        children.append(point_light("DiamondGlow", (x, 2.0, z + 0.6), (0.5, 0.85, 1.0), 1.4, 4.0))

    start = (level["start"][0], 0, level["start"][1])
    player_model = character("PlayerModel", PLAYER_MATERIAL)
    player_model["entity"]["script"] = {"path": SCRIPTS + "/actor.lua", "overrides": {}}
    children.append(actor("Player", start, 0.0, [player_model], {
        "CapsuleColliderComponent": {
            "radius": 0.3,
            "sideHeight": 0.9,
            "offset": v3(0, 0.85, 0),
            "isMoveable": False,
            "isKinematic": True,
            "isSleepable": False,
            "gravity": v3(0, 0, 0),
            "material": 2,
        },
    }))

    for i, path in enumerate(level["patrols"]):
        warden = "Warden%d" % (i + 1)
        (x, z), (nx, nz) = path[0], path[1]
        lantern = actor(warden + "Lantern", (0.25, 1.35, -0.45), 0.0)
        lantern["entity"]["components"]["TransformComponent"] = transform((0.25, 1.35, -0.45), 0.0, -0.22)
        lantern["entity"]["components"]["SpotLightComponent"] = {
            "diffuseColor": color(0.55, 1.0, 0.75),
            "ambientColor": color(0.0, 0.0, 0.0),
            "diffuseIntensity": 5.0,
            "attConst": 0.5,
            "attLin": 0.2,
            "attQuad": 0.04,
            "range": 10.0,
            "spot": 2.0,
            "angleRange": 0.52,
        }
        model = character(warden + "Model", MATERIALS + "/warden.anim.rmat")
        model["entity"]["script"] = {"path": SCRIPTS + "/actor.lua", "overrides": {}}
        children.append(actor(warden, (x, 0, z), yaw_to(nx - x, nz - z), [model, lantern]))

    npc_x, npc_z = stage["npc"]
    player_x, player_z = stage["player"]
    npc_model = character("NpcModel", materials + "npc.anim.rmat")
    npc_model["entity"]["components"]["AnimatedModelComponent"]["isVisible"] = False
    npc_model["entity"]["script"] = {"path": SCRIPTS + "/actor.lua", "overrides": {}}
    children.append(actor("Npc", (npc_x, 0, npc_z), yaw_to(player_x - npc_x, player_z - npc_z), [npc_model]))
    # Off until the closing dialogue, where it lights the face of whoever stands at the goal
    camera_x, camera_z = stage["camera"]
    key = point_light("KeyLight", (npc_x + (camera_x - npc_x) * 0.3, 2.3, npc_z + (camera_z - npc_z) * 0.45),
                      (1.0, 0.86, 0.72), 0.0, 6.0)
    key["entity"]["script"] = {"path": SCRIPTS + "/actor.lua", "overrides": {}}
    children.append(key)

    # The chapter's boss waits at the goal, unseen until the player gets there
    boss_model = character("BossModel", materials + "boss.anim.rmat")
    boss_model["entity"]["components"]["AnimatedModelComponent"]["isVisible"] = False
    boss_model["entity"]["components"]["TransformComponent"] = transform(scale=(BOSS_SCALE,) * 3)
    boss_model["entity"]["script"] = {"path": SCRIPTS + "/actor.lua", "overrides": {}}
    children.append(actor("Boss", (npc_x, 0, npc_z), yaw_to(player_x - npc_x, player_z - npc_z), [boss_model]))

    children.extend(module_entities(level))

    camera_id = Ids.take()
    camera = actor("Camera", (0, 3.0, 22), 0.0, extra={
        "CameraComponent": {"fov": 0.9, "near": 0.1, "far": 120.0, "aspectRatio": {"x": 16.0, "y": 9.0}},
    })
    camera["ID"] = camera_id
    camera["entity"]["components"]["TransformComponent"] = transform((start[0], 3.0, start[2] + 2.8), 0.0, -0.25)
    children.append(camera)

    # Moonlight falls towards +x, -y, -z so the faces the camera usually sees are lit
    fx, fy, fz = 0.4, -0.8, -0.45
    length = math.sqrt(fx * fx + fy * fy + fz * fz)
    moon = transform((0, 10, 0), yaw_to(fx, fz), math.asin(fy / length))
    children.append(scene("Moonlight", {
        "TransformComponent": moon,
        "DirectionalLightComponent": {
            "diffuseColor": color(*ambience["moon_color"]),
            "ambientColor": color(*(round(c * 0.22, 3) for c in ambience["moon_color"])),
            "diffuseIntensity": ambience["moon_strength"],
            "castShadows": True,
            "shadowStrength": 0.8,
            "shadowDistance": 40.0,
        },
    }))
    children.append(scene("NightSky", {
        "TransformComponent": transform(),
        "SkyComponent": {"skyMaterial": MATERIALS + "/night.sky.rmat", "skySphere": "rootex/assets/sky.obj"},
    }))
    children.append(actor("HUD", (0, 0, 0), 0.0, extra={"UIComponent": {"filePath": BASE + "/ui/hud.rml"}}))

    root = scene(name, {"TransformComponent": transform()}, children, script=SCRIPTS + "/raid.lua")
    root["sceneFile"] = scene_path
    root["settings"]["camera"] = camera_id
    root["settings"]["inputSchemes"] = {"Raid": {"active": True, "bools": input_bindings(), "floats": []}}
    root["settings"]["startScheme"] = "Raid"
    return root


def module_entities(level):
    """Entities asked for by tools/{ui,audio,fx}_entities.py, each with entities(ctx) -> [scenes].

    ctx has level, next_id(), and the helpers scene, actor, transform, point_light, v3 and color.
    """
    ctx = types.SimpleNamespace(level=level, next_id=Ids.take, scene=scene, actor=actor, transform=transform,
                                point_light=point_light, v3=v3, color=color)
    found = []
    for module in ("ui", "audio", "fx"):
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), module + "_entities.py")
        if os.path.exists(path):
            found.extend(runpy.run_path(path)["entities"](ctx))
    return found


def point_light(name, pos, rgb, intensity, reach):
    return scene(name, {
        "TransformComponent": transform(pos),
        "PointLightComponent": {
            "diffuseColor": color(*rgb),
            "ambientColor": color(0.0, 0.0, 0.0),
            "diffuseIntensity": intensity,
            "attConst": 0.6,
            "attLin": 0.5,
            "attQuad": 0.2,
            "range": reach,
        },
    })


def input_bindings():
    """Keyboard bindings. Codes are gainput::Key values."""
    keys = [
        ("RaidForward", 87), ("RaidLeft", 65), ("RaidBack", 83), ("RaidRight", 68),
        ("RaidRun", 129), ("RaidRunRight", 137), ("RaidStrike", 69), ("RaidRestart", 82),
        ("RaidEscape", 0), ("RaidConfirm", 127), ("RaidSpace", 32),
        ("RaidChoice1", 49), ("RaidChoice2", 50), ("RaidChoice3", 51), ("RaidChoice4", 52),
        ("RaidChoice5", 53), ("RaidChoice6", 54), ("RaidParry", 70), ("RaidDodge", 81), ("RaidUp", 99), ("RaidDown", 100),
    ]
    return [{"device": 1, "button": button, "inputEvent": event} for event, button in keys]


# ---------------------------------------------------------------- output
def write(path, data):
    full = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "wb") as f:
        f.write(data if isinstance(data, bytes) else data.encode("utf-8"))


def write_json(path, value):
    write(path, json.dumps(value, indent=4) + "\n")


def scene_path_of(level):
    return "%s/scenes/%s.scene.json" % (BASE, level["id"])


def glass_name(rgb):
    return "lampglass_" + "".join("%02x" % int(c * 255) for c in rgb)


LUA_KEYWORDS = set("and break do else elseif end false for function goto if in local nil not or repeat "
                   "return then true until while".split())


def lua(value, indent=""):
    """A Python value as a Lua literal. Text is shown by RmlUi, so markup characters are escaped."""
    if isinstance(value, str):
        return json.dumps(value.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"),
                          ensure_ascii=False)
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return "%g" % value
    inner = indent + "\t"
    if isinstance(value, dict):
        items = ["%s = %s" % (k if k.isidentifier() and k not in LUA_KEYWORDS else "[%s]" % lua(k), lua(v, inner)) for k, v in value.items()]
    else:
        items = [lua(v, inner) for v in value]
        if all(isinstance(v, (int, float)) for v in value):
            return "{ %s }" % ", ".join(items)
    return "{\n%s%s}" % ("".join("%s%s,\n" % (inner, item) for item in items), indent)


def level_lua(level, levels):
    number = levels.index(level)
    data = {
        "title": level["title"],
        "objective": level["objective"],
        "opening": level["opening"],
        "dialogue": level["dialogue"],
        # x, z, half x, half z
        "obstacles": obstacles(level),
        # x, y, z, range
        "lamps": lamps_of(level),
        "patrols": level["patrols"],
        "start": level["start"],
        # x, z, radius
        "goal": level["goal"],
        "chapter": level["chapter"],
        "cutscene": cutscene(level),
        # Scene files by chapter number
        "chapters": {"[%d]" % other["chapter"]: scene_path_of(other) for other in levels},
    }
    if number + 1 < len(levels):
        data["nextScene"] = scene_path_of(levels[number + 1])
    data["firstScene"] = scene_path_of(levels[0])
    chapters = data.pop("chapters")
    text = lua(data)
    rows = "".join("\t\t[%d] = %s,\n" % (other["chapter"], lua(scene_path_of(other))) for other in levels)
    text = text[:-1] + "\tchapters = {\n%s\t},\n}" % rows
    return "-- Generated by game/stealth/tools/build_level.py. Do not edit by hand.\nreturn " + text + "\n"


def basic_material(rgb, lit=True, diffuse=None):
    material = {"color": color(*rgb), "isLit": 1 if lit else 0, "specIntensity": 0.08, "specPower": 30.0}
    if diffuse:
        material["diffuse"] = diffuse
    return material


def anim_material(rgb):
    return {
        "color": color(*rgb),
        "diffuse": PLAYER_TEXTURES + "akai_diffuse.png",
        "normal": PLAYER_TEXTURES + "akai_normal.png",
        "hasNormal": 1,
        "isLit": 1,
        "specIntensity": 0.2,
        "specPower": 100.0,
    }


def floor_png(size=512, columns=11, rows=14):
    """Flagstones, so that movement over the floor is readable."""
    rng = random.Random(7)
    shades = [[rng.uniform(0.75, 1.0) for _ in range(columns)] for _ in range(rows)]
    raw = bytearray()
    for y in range(size):
        raw.append(0)
        row = int(y * rows / size)
        for x in range(size):
            shifted = x * columns / size + 0.5 * (row % 2)
            column = int(shifted) % columns
            edge = (shifted % 1) < 0.04 or ((y * rows / size) % 1) < 0.05
            level = 0.45 if edge else shades[row][column] * rng.uniform(0.93, 1.0)
            value = int(255 * level)
            raw += bytes((value, value, value, 255))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))


def night_dds(size=128):
    """A small cube map: dark blue gradient, stars and a moon."""
    rng = random.Random(11)
    mx, my, mz = -0.4, 0.55, -0.73
    ml = math.sqrt(mx * mx + my * my + mz * mz)
    moon = (mx / ml, my / ml, mz / ml)
    faces = [
        lambda u, v: (1, -v, -u), lambda u, v: (-1, -v, u),
        lambda u, v: (u, 1, v), lambda u, v: (u, -1, -v),
        lambda u, v: (u, -v, 1), lambda u, v: (-u, -v, -1),
    ]
    pixels = bytearray()
    for face in faces:
        for y in range(size):
            for x in range(size):
                d = face(2 * (x + 0.5) / size - 1, 2 * (y + 0.5) / size - 1)
                length = math.sqrt(sum(c * c for c in d))
                d = [c / length for c in d]
                up = max(d[1], 0.0)
                r, g, b = 22 - 17 * up, 30 - 22 * up, 56 - 36 * up
                facing = sum(a * c for a, c in zip(d, moon))
                if facing > 0.9988:
                    r, g, b = 232, 236, 245
                elif facing > 0.97:
                    glow = ((facing - 0.97) / 0.0288) ** 3 * 60
                    r, g, b = r + glow, g + glow, b + glow
                elif d[1] > 0.02 and rng.random() < 0.004:
                    star = rng.uniform(90, 210)
                    r, g, b = star, star, star
                pixels += bytes((int(r), int(g), int(b), 255))

    header = struct.pack("<4sIIIIIII44x", b"DDS ", 124, 0x100F, size, size, size * 4, 0, 0)
    header += struct.pack("<II4sIIIII", 32, 0x41, b"\0\0\0\0", 32, 0x000000FF, 0x0000FF00, 0x00FF0000, 0xFF000000)
    header += struct.pack("<IIIII", 0x1008, 0xFE00, 0, 0, 0)
    assert len(header) == 128
    return header + bytes(pixels)


def load_levels():
    paths = sorted(glob.glob(os.path.join(ROOT, LEVELS, "*.py")))
    levels = sorted((runpy.run_path(path)["LEVEL"] for path in paths), key=lambda level: level["chapter"])
    assert len({level["id"] for level in levels}) == len(levels), "two chapters share an id"
    assert len({level["chapter"] for level in levels}) == len(levels), "two chapters share a number"
    return levels


def scaled_up(rgb, factor):
    """Past 1 to lift the character texture, which is very dark."""
    return tuple(round(c * factor, 3) for c in rgb)


def scaled(rgb, factor):
    return tuple(round(min(c * factor, 1.0), 3) for c in rgb)


def main():
    levels = load_levels()
    for level in levels:
        check_level(level)
    write(TEXTURES + "/floor.png", floor_png())
    write(TEXTURES + "/night.dds", night_dds())
    materials = {
        "iron": basic_material((0.12, 0.11, 0.12)),
        "door": basic_material((0.30, 0.17, 0.08)),
        "wardstone": basic_material((0.35, 0.80, 0.95), lit=False),
    }
    for level in levels:
        name, ambience = level["id"], level["ambience"]
        materials[name + "_floor"] = basic_material(ambience["floor_color"], diffuse=TEXTURES + "/floor.png")
        materials[name + "_wall"] = basic_material(ambience["wall_color"])
        materials[name + "_pillar"] = basic_material(scaled(ambience["wall_color"], 1.4))
        for lamp in level["lamps"]:
            r, g, b = lamp[4]
            materials[glass_name(lamp[4])] = basic_material(scaled((r, g * 1.15, b * 1.4), 1.0), lit=False)
        speaker = level["dialogue"]["start"]["speaker"]
        write_json("%s/%s_npc.anim.rmat" % (MATERIALS, name), anim_material(scaled_up(NPC_TINTS.get(speaker, (0.9, 0.65, 1.0)), 3.5)))
    for level in levels:
        write_json("%s/%s_boss.anim.rmat" % (MATERIALS, level["id"]),
                   anim_material(BOSS_TINTS[BOSSES[level["chapter"]]]))
    write("%s/clips.lua" % SCRIPTS, "-- Generated by game/stealth/tools/build_level.py. Do not edit by hand.\n"
          "return " + lua({clip: True for clip in CLIPS} or {"none": True}) + "\n")
    for name, material in materials.items():
        write_json("%s/%s.basic.rmat" % (MATERIALS, name), material)
    write_json(MATERIALS + "/warden.anim.rmat", anim_material((0.45, 0.85, 0.75)))
    write_json(MATERIALS + "/night.sky.rmat", {"sky": TEXTURES + "/night.dds"})
    for level in levels:
        write("%s/levels/%s.lua" % (SCRIPTS, level["id"]), level_lua(level, levels))
        write_json(scene_path_of(level), build_scene(level))
        print("Chapter %d: wrote %s with %d scenes" % (level["chapter"], scene_path_of(level), Ids.next - 1))


if __name__ == "__main__":
    main()
