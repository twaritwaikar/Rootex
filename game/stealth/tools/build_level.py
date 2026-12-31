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
SURFACES = TEXTURES + "/surfaces"  # made by tools/gen_textures.py
SHADERS = BASE + "/shaders"

PLAYER_FBX = "game/assets/models/player/player.fbx"
PLAYER_MATERIAL = "game/assets/materials/player/Akai_MAT.anim.rmat"
PLAYER_TEXTURES = "game/assets/models/player/textures/"
CUBE = "rootex/assets/cube.obj"
CUTOUT_MODELS = BASE + "/models/cutouts"
cutouts = runpy.run_path(os.path.join(os.path.dirname(os.path.abspath(__file__)), "cutouts.py"))
CUBE_MATERIAL = "rootex/assets/materials/default.basic.rmat"
stages = runpy.run_path(os.path.join(os.path.dirname(os.path.abspath(__file__)), "boss_stages.py"))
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
# Crouch, combat movement and more attacks, named after their files: CrouchWalk.fbx is "crouchWalk"
for _path in sorted(glob.glob(os.path.join(ROOT, ANIMATIONS, "combat", "*.fbx"))):
    _stem = os.path.basename(_path)[:-4]
    CLIPS[_stem[0].lower() + _stem[1:]] = "%s/combat/%s.fbx" % (ANIMATIONS, _stem)
# The victory routines (tools/gen_victory.py)
for _path in sorted(glob.glob(os.path.join(ROOT, ANIMATIONS, "dance", "routines", "*.fbx"))):
    _stem = os.path.basename(_path)[:-4]
    CLIPS[_stem] = "%s/dance/routines/%s.fbx" % (ANIMATIONS, _stem)

# The engine's limits (register_locations_pixel_shader.h)
MAX_LAMPS = 16
MAX_WARDENS = 8
PROBE_SPACING = 8.0  # metres between light probes, at most

# The sky's horizon, which distant scenery fades into (shaders/night_sky_pixel_shader.hlsl)
HORIZON = (0.085, 0.040, 0.075)

# Surface of each part of a chapter: (texture, tint, repeats per metre, puddles/polish, shine).
# The textures carry the colour (tools/gen_textures.py); the tints only lean each chapter one way.
THEMES = {
    "raid": {
        "floor": ("flagstone", (0.82, 0.80, 0.84), 0.22, 1.0, 0.2),
        "wall": ("ashlar", (0.86, 0.82, 0.88), 0.34, 0.0, 0.15),
        "low": ("hedge", (0.95, 0.95, 1.0), 0.6, 0.0, 0.15),
        "pillar": ("carved", (0.92, 0.88, 0.92), 0.6, 0.0, 0.2),
    },
    "study": {
        "floor": ("planks", (0.90, 0.80, 0.78), 0.34, 0.7, 0.3),
        "wall": ("books", (0.90, 0.82, 0.84), 1 / 2.4, 0.0, 0.2),
        "pillar": ("carved", (0.92, 0.76, 0.76), 0.6, 0.0, 0.2),
    },
    "ch3_weak_island": {
        "floor": ("cracked", (0.88, 0.76, 0.74), 0.22, 1.0, 0.2),
        "wall": ("rubble", (0.90, 0.76, 0.76), 0.34, 0.0, 0.1),
        "pillar": ("rubble", (0.96, 0.82, 0.78), 0.6, 0.0, 0.1),
    },
    "ch4_diamond": {
        "floor": ("marble", (0.66, 0.62, 0.78), 1 / 3.0, 0.9, 0.35),
        "wall": ("crystal", (0.84, 0.80, 0.96), 0.3, 0.2, 0.3),
        "pillar": ("marble", (0.78, 0.66, 0.84), 0.55, 0.0, 0.35),
    },
}

# The key light of each chapter, warmed away from plain moonlight: it casts the long moving shadows
MOONS = {1: (0.64, 0.50, 0.74), 2: (0.74, 0.48, 0.60), 3: (0.82, 0.46, 0.44), 4: (0.60, 0.42, 0.84)}

# Faint outline light, strength in alpha (above 0 also marks a character for the shader). Neutral, so that
# characters take their colour from the scene's lamps and environment; kinds differ only in warmth
HERO_RIM = (0.80, 0.79, 0.78, 0.22)
WARDEN_RIM = (0.78, 0.82, 0.76, 0.18)
NPC_RIM = (0.90, 0.80, 0.70, 0.2)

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


def probe_points(level):
    """Where the environment light is captured (LightProbeComponent): a grid a few steps apart over the
    floor, at chest height and clear of walls and props. A level may list its own "probes" instead."""
    if "probes" in level:
        return level["probes"]
    boxes = obstacles(level)
    half_x = max(abs(x) + hx for x, _, hx, _, _ in level["walls"])
    half_z = max(abs(z) + hz for _, z, _, hz, _ in level["walls"])
    across, along = math.ceil(2 * half_x / PROBE_SPACING), math.ceil(2 * half_z / PROBE_SPACING)
    points = []
    for i in range(across):
        for j in range(along):
            x = -half_x + (i + 0.5) * 2 * half_x / across
            z = -half_z + (j + 0.5) * 2 * half_z / along
            # Nudged out of whatever stands on the spot
            for dx, dz in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1), (1.5, 1.5), (-1.5, -1.5)):
                if not blocked(boxes, x + dx, z + dz, 0.6):
                    points.append((round(x + dx, 2), 1.5, round(z + dz, 2)))
                    break
    return points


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
    check_hubs(level)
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


# ---------------------------------------------------------------- combat hubs
# A fight needs, clear of everything, this much about a hub's middle: metres behind and ahead along the way
# the hero faces, and to their left (the camera's side, on their right, has the hub's "room")
HUB_BEHIND, HUB_AHEAD, HUB_LEFT, HUB_ROOM = 5.0, 3.0, 2.0, 4.0
FACES = {"n": (0, -1), "s": (0, 1), "e": (1, 0), "w": (-1, 0)}


def check_hubs(level):
    boxes = obstacles(level)
    name = level["id"]
    assert 2 <= len(level["hubs"]) <= 3, "%s: a chapter has 2 or 3 combat hubs" % name
    for hub in level["hubs"]:
        fx, fz = FACES[hub["face"]]
        assert hub["room"] >= HUB_ROOM, "%s: hub %s is too narrow" % (name, hub["name"])
        corners = [(hub["x"] + fx * along - fz * across, hub["z"] + fz * along + fx * across)
                   for along in (-HUB_BEHIND, HUB_AHEAD) for across in (-HUB_LEFT, hub["room"])]
        xs, zs = [x for x, _ in corners], [z for _, z in corners]
        for bx, bz, hx, hz in boxes:
            assert not (bx - hx < max(xs) and bx + hx > min(xs) and bz - hz < max(zs) and bz + hz > min(zs)), \
                "%s: something at (%s, %s) stands in hub %s" % (name, bx, bz, hub["name"])


# Floor inlay which marks a hub, by chapter: (sides of the ring, radius, material of the band, which sides
# are broken away)
HUB_RINGS = {
    1: (8, 3.1, "%s_coping", ()),     # the courtyard's eight-cornered stone
    2: (24, 2.9, "%s_coping", ()),    # a round working circle
    3: (16, 3.0, "cut_ink", (2, 3, 9, 13)),  # a scorched ring, broken
    4: (4, 3.3, "%s_coping", ()),     # the Diamond's own shape
}


def hub_dressing(level):
    """Flat inlays on the floor: nothing to walk into, to see past or to catch the camera."""
    sides, radius, band, broken = HUB_RINGS[level["chapter"]]
    band = band % level["id"] if "%s" in band else band
    found = []
    for number, hub in enumerate(level["hubs"], 1):
        def inlay(part, x, z, length, width, yaw, material, lift):
            found.append(cube("Hub%d%s" % (number, part), (x, lift / 2, z), (length, lift, width), material,
                              yaw=yaw, shadows=False))

        step = math.tau / sides
        turn = 0.0 if sides == 4 else step / 2
        for ring, (r, width, material, lift) in enumerate(((radius, 0.32, band, 0.02), (radius - 0.55, 0.07, "iron", 0.024))):
            side = 2 * r * math.tan(step / 2)
            for i in range(sides):
                if i in broken:
                    continue
                angle = turn + i * step + step / 2 if sides == 4 else i * step
                inlay("Ring%d_%d" % (ring, i), hub["x"] + math.sin(angle) * r, hub["z"] + math.cos(angle) * r,
                      side + width * math.tan(step / 2), width, angle, material, lift)
        # studs at the four quarters, and one under the middle
        for i in range(4):
            angle = i * math.pi / 2
            inlay("Stud%d" % i, hub["x"] + math.sin(angle) * radius, hub["z"] + math.cos(angle) * radius,
                  0.4, 0.4, angle + math.pi / 4, "iron", 0.05)
        inlay("Heart", hub["x"], hub["z"], 0.7, 0.7, math.pi / 4, "iron", 0.018)
    return found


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
                "diffuseIntensity": 3.7,
                "attConst": 0.5,
                "attLin": 0.3,
                "attQuad": 0.12,
                "range": reach,
            },
        }, scene_id=lamp_id))
        children.append(cube(lamp + "Post", (x, (y - 0.3) / 2, z), (0.14, y - 0.3, 0.14), "iron"))
        children.append(cube(lamp + "Glass", (x, y, z), (0.3, 0.4, 0.3), glass_name(rgb), shadows=False))
        children.append(cube(lamp + "Hood", (x, y + 0.24, z), (0.46, 0.08, 0.46), "iron", shadows=False))
        children.append(cube(lamp + "Finial", (x, y + 0.33, z), (0.14, 0.12, 0.14), "iron", yaw=math.pi / 4, shadows=False))
        children.append(cube(lamp + "Collar", (x, y - 0.24, z), (0.4, 0.07, 0.4), "iron", shadows=False))

    half_x = max(abs(x) + hx for x, _, hx, _, _ in level["walls"])
    half_z = max(abs(z) + hz for _, z, _, hz, _ in level["walls"])
    children.append(cube("Floor", (0, -0.1, 0), (2 * half_x, 0.2, 2 * half_z), name + "_floor", shadows=False))
    for i, (x, z, hx, hz, height) in enumerate(level["walls"]):
        low = height < 3 and "low" in THEMES[name]
        material = name + ("_low" if low else "_wall")
        children.append(cube("Wall%d" % (i + 1), (x, height / 2, z), (2 * hx, height, 2 * hz), material, solid=True))
        if not low:
            # Coping stones and a plinth break up the plain box
            children.append(cube("Wall%dCap" % (i + 1), (x, height + 0.07, z), (2 * hx + 0.16, 0.14, 2 * hz + 0.16),
                                 name + "_coping", shadows=False))
            children.append(cube("Wall%dFoot" % (i + 1), (x, 0.13, z), (2 * hx + 0.1, 0.26, 2 * hz + 0.1),
                                 name + "_coping", shadows=False))
    for i, (x, z) in enumerate(level["pillars"]):
        children.append(cube("Pillar%d" % (i + 1), (x, 1.5, z), (1.4, 3.0, 1.4), name + "_pillar", solid=True))
        children.append(cube("Pillar%dCap" % (i + 1), (x, 3.09, z), (1.66, 0.18, 1.66), name + "_coping", shadows=False))
        children.append(cube("Pillar%dFoot" % (i + 1), (x, 0.13, z), (1.58, 0.26, 1.58), name + "_coping", shadows=False))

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

    def cut_out(entity, mesh, pos, yaw, size, material):
        children.append(scene(entity, {
            "TransformComponent": transform(pos, yaw, 0.0, size),
            "ModelComponent": {
                "resFile": "%s/%s.obj" % (CUTOUT_MODELS, mesh),
                "materialOverrides": {CUBE_MATERIAL: "%s/%s.basic.rmat" % (MATERIALS, material)},
                "castShadows": False,
                "affectingStaticLights": [],
            },
        }))

    cutouts["place"](level, cut_out)
    children.extend(hub_dressing(level))

    start = (level["start"][0], 0, level["start"][1])
    player_model = character("PlayerModel", MATERIALS + "/hero.anim.rmat")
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

    children.append(boss_stage(level))
    children.extend(module_entities(level))
    for i, point in enumerate(list(probe_points(level)) + stages["probe_points"](level)):
        children.append(scene("LightProbe%d" % (i + 1), {
            "TransformComponent": transform(point),
            "LightProbeComponent": {},
        }))

    camera_id = Ids.take()
    camera = actor("Camera", (0, 3.0, 22), 0.0, extra={
        "CameraComponent": {"fov": 0.9, "near": 0.1, "far": 120.0, "aspectRatio": {"x": 16.0, "y": 9.0}},
    })
    camera["ID"] = camera_id
    camera["entity"]["components"]["CameraComponent"]["postProcessingDetails"] = post_processing(level["chapter"])
    camera["entity"]["components"]["TransformComponent"] = transform((start[0], 3.0, start[2] + 2.8), 0.0, -0.25)
    children.append(camera)
    # Weapons, straps and enemy models
    runpy.run_path(os.path.join(os.path.dirname(os.path.abspath(__file__)), "character_entities.py"))["apply"](
        types.SimpleNamespace(level=level, children=children, lamp_ids=LAMP_IDS, clips=CLIPS, scene=scene,
                              transform=transform, v3=v3))

    # Moonlight falls towards +x, -y, -z so the faces the camera usually sees are lit
    fx, fy, fz = 0.4, -0.8, -0.45
    length = math.sqrt(fx * fx + fy * fy + fz * fz)
    moon = transform((0, 10, 0), yaw_to(fx, fz), math.asin(fy / length))
    children.append(scene("Moonlight", {
        "TransformComponent": moon,
        "DirectionalLightComponent": {
            "diffuseColor": color(*MOONS[level["chapter"]]),
            "ambientColor": color(*(round(c * 0.26, 3) for c in MOONS[level["chapter"]])),
            "diffuseIntensity": round(ambience["moon_strength"] * 2.1, 3),
            "castShadows": True,
            "shadowStrength": 0.92,
            "shadowDistance": 40.0,
        },
    }))
    children.append(scene("Haze", {
        "TransformComponent": transform(),
        "FogComponent": {"near": 14.0, "far": 85.0, "color": color(*HORIZON)},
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


def boss_stage(level):
    """The boss's own battle stage (tools/boss_stages.py), outside the level."""
    def model(name, mesh, material):
        return scene(name, {
            "TransformComponent": transform(),
            "ModelComponent": {
                "resFile": mesh,
                "materialOverrides": {CUBE_MATERIAL: "%s/%s.basic.rmat" % (MATERIALS, material)},
                "castShadows": False,
                "affectingStaticLights": [],
            },
        })

    ctx = types.SimpleNamespace(scene=scene, actor=actor, transform=transform, point_light=point_light, cube=cube,
                                model=model)
    return stages["entities"](level, ctx)


def module_entities(level):
    """Entities asked for by tools/{ui,audio,fx,debug,post}_entities.py, each with entities(ctx) -> [scenes].

    ctx has level, next_id(), and the helpers scene, actor, transform, point_light, v3 and color.
    """
    ctx = types.SimpleNamespace(level=level, next_id=Ids.take, scene=scene, actor=actor, transform=transform,
                                point_light=point_light, v3=v3, color=color)
    found = []
    for module in ("ui", "audio", "fx", "debug", "post"):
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
        ("RaidEscape", 0), ("RaidConfirm", 127), ("RaidSpace", 32), ("RaidParry", 70),
        ("RaidChoice1", 49), ("RaidChoice2", 50), ("RaidChoice3", 51), ("RaidChoice4", 52),
        ("RaidChoice5", 53), ("RaidChoice6", 54), ("RaidUp", 99), ("RaidDown", 100),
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
        "hubs": level["hubs"],
        "chapter": level["chapter"],
        "cutscene": cutscene(level),
        "stage": stages["layout"](level),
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


def anim_material(rgb, rim):
    return {
        "color": color(*rgb),
        "diffuse": PLAYER_TEXTURES + "akai_diffuse.png",
        "normal": PLAYER_TEXTURES + "akai_normal.png",
        "hasNormal": 1,
        "isLit": 1,
        "specIntensity": 0.16,
        "specPower": 60.0,
        "rim": color(*rim),
    }


def surface_material(surface):
    """A textured, normal mapped material, mapped from world space so that it tiles at one scale everywhere."""
    texture, tint, tiling, wetness, shine = surface
    return {
        "color": color(*tint),
        "isLit": 1,
        "diffuse": "%s/%s_albedo.png" % (SURFACES, texture),
        "normal": "%s/%s_normal.png" % (SURFACES, texture),
        "specular": "%s/%s_spec.png" % (SURFACES, texture),
        "hasNormal": 1,
        "specIntensity": shine,
        "specPower": 40.0,
        "tiling": round(tiling, 4),
        "wetness": wetness,
    }


def post_processing(chapter):
    """Bloom on what is brighter than the lit stone (lamps, wards, stars), FXAA and the colour grade."""
    details = {"is" + name: False for name in ("GodRays", "Sepia", "Monochrome", "GaussianBlur", "ToneMap")}
    details.update({
        "isPostProcessing": True, "isASSAO": True, "isBloom": True, "isFXAA": True,
        "gradeStyle": chapter, "gradeStylise": 1.0, "isPlanarReflections": True, "isLampShadows": True, "gradeCombat": 0.0, "gradeImpact": 0.0, "gradeGrain": 0.022,
        "bloomThreshold": 0.66, "bloomSize": 3.5, "bloomBrightness": 1.0, "bloomValue": 1.7, "bloomBase": 1.02,
        "bloomSaturation": 1.05, "bloomBaseSaturation": 1.0, "gaussianBlurMultiplier": 1.0,
        "toneMapExposure": 0.0, "toneMapOperator": 0, "toneMapTransferFunction": 0, "toneMapWhiteNits": 200.0,
        "assaoRadius": 0.8, "assaoDetailShadowStrength": 0.3, "assaoBlurPassCount": 2, "assaoFadeOutFrom": 40.0,
        "assaoFadeOutTo": 80.0, "assaoHorizonAngleThreshold": 0.1, "assaoQualityLevel": 2, "assaoShadowClamp": 0.85,
        "assaoShadowMultiplier": 1.35, "assaoShadowPower": 1.8, "assaoSharpness": 0.98, "assaoAdaptiveQualityLimit": 0.45,
        "customPostProcessing": {SHADERS + "/grade_pixel_shader.hlsl": True},
    })
    return details


def night_dds(size=128):
    """A small cube map of the sky in shaders/night_sky_pixel_shader.hlsl, for reflections."""
    rng = random.Random(11)
    worlds = [((0.30, 0.33, -0.91), 0.15, (210, 176, 118)), ((-0.58, 0.46, -0.67), 0.055, (190, 50, 76)),
              ((-0.70, 0.30, 0.65), 0.085, (132, 40, 50))]
    worlds = [([c / math.sqrt(sum(d * d for d in centre)) for c in centre], radius, rgb)
              for centre, radius, rgb in worlds]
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
                up = max(d[1], 0.0) ** 0.45
                rgb = [255 * (h + (z - h) * up) for h, z in zip(HORIZON, (0.012, 0.008, 0.018))]
                across = 0.55 * d[0] + 0.62 * d[1] + 0.56 * d[2]
                mist = math.exp(-across * across * 11) * 30
                rgb = [rgb[0] + mist * 0.8, rgb[1] + mist * 0.3, rgb[2] + mist * 0.7]
                if d[1] > 0.02 and rng.random() < 0.006:
                    rgb = [rng.uniform(100, 220)] * 3
                for centre, radius, tint in worlds:
                    away = math.sqrt(sum((a - c) ** 2 for a, c in zip(d, centre)))
                    if away < radius:
                        rgb = list(tint)
                pixels += bytes([min(255, int(c)) for c in rgb] + [255])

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
    if not os.path.isdir(os.path.join(ROOT, SURFACES)):
        runpy.run_path(os.path.join(os.path.dirname(os.path.abspath(__file__)), "gen_textures.py"))["main"]()
    write(TEXTURES + "/night.dds", night_dds())
    cutouts["write"](write, CUTOUT_MODELS)
    materials = {
        "iron": dict(basic_material((0.12, 0.11, 0.14)), specIntensity=0.7, specPower=40.0),
        "door": surface_material(("planks", (0.50, 0.32, 0.22), 0.8, 0.0, 0.3)),
        "wardstone": basic_material((0.35, 0.80, 0.95), lit=False),
    }
    for name, rgb in list(cutouts["MATERIALS"].items()) + list(stages["MATERIALS"].items()):
        materials[name] = basic_material(rgb, lit=False)
    for name, surface in stages["SURFACES"].items():
        materials[name] = surface_material(surface)
    stages["write"](write, [level["chapter"] for level in levels])
    for level in levels:
        name, ambience = level["id"], level["ambience"]
        theme = THEMES[name]
        for part, surface in theme.items():
            materials["%s_%s" % (name, part)] = surface_material(surface)
        wall_tint = theme["wall"][1] if theme["wall"][0] != "books" else (0.62, 0.45, 0.40)
        materials[name + "_coping"] = surface_material(("coping", scaled(wall_tint, 1.2), 0.8, 0.0, 0.25))
        for lamp in level["lamps"]:
            r, g, b = lamp[4]
            materials[glass_name(lamp[4])] = basic_material(scaled((r, g * 1.15, b * 1.4), 1.0), lit=False)
        speaker = level["dialogue"]["start"]["speaker"]
        write_json("%s/%s_npc.anim.rmat" % (MATERIALS, name), anim_material(scaled_up(NPC_TINTS.get(speaker, (0.9, 0.65, 1.0)), 1.7), NPC_RIM))
    for level in levels:
        tint = BOSS_TINTS[BOSSES[level["chapter"]]]
        write_json("%s/%s_boss.anim.rmat" % (MATERIALS, level["id"]),
                   anim_material(scaled_up(tint, 0.6), scaled(tint, 1 / max(tint)) + (0.3,)))
    write("%s/clips.lua" % SCRIPTS, "-- Generated by game/stealth/tools/build_level.py. Do not edit by hand.\n"
          "return " + lua({clip: True for clip in CLIPS} or {"none": True}) + "\n")
    for name, material in materials.items():
        write_json("%s/%s.basic.rmat" % (MATERIALS, name), material)
    write_json(MATERIALS + "/warden.anim.rmat", anim_material((0.88, 0.96, 0.92), WARDEN_RIM))
    write_json(MATERIALS + "/hero.anim.rmat", anim_material((1.12, 1.09, 1.08), HERO_RIM))
    write_json(MATERIALS + "/night.sky.rmat",
               {"sky": TEXTURES + "/night.dds", "shader": SHADERS + "/night_sky_pixel_shader.hlsl"})
    for level in levels:
        write("%s/levels/%s.lua" % (SCRIPTS, level["id"]), level_lua(level, levels))
        write_json(scene_path_of(level), build_scene(level))
        print("Chapter %d: wrote %s with %d scenes" % (level["chapter"], scene_path_of(level), Ids.next - 1))


if __name__ == "__main__":
    main()
