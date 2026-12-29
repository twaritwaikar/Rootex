"""Regenerates the raid level: scene JSON, level.lua, materials and textures.

Run from anywhere: python game/stealth/tools/build_level.py
Uses only the standard library.
"""
import json
import math
import os
import random
import struct
import zlib

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
BASE = "game/stealth"
SCENE_PATH = BASE + "/scenes/raid.scene.json"
SCRIPTS = BASE + "/scripts"
MATERIALS = BASE + "/materials"
TEXTURES = BASE + "/textures"

PLAYER_FBX = "game/assets/models/player/player.fbx"
PLAYER_MATERIAL = "game/assets/materials/player/Akai_MAT.anim.rmat"
PLAYER_TEXTURES = "game/assets/models/player/textures/"
CUBE = "rootex/assets/cube.obj"
CUBE_MATERIAL = "rootex/assets/materials/default.basic.rmat"
MODEL_SCALE = 0.9

# ---------------------------------------------------------------- layout (x east, z south)
HALF_X, HALF_Z = 15.0, 20.0
WALL_HEIGHT = 2.6

# name, centre x, centre z, size x, size z, height, material
WALLS = [
    ("NorthWall", 0, -20.5, 32, 1, 3.6, "wall"),
    ("SouthWall", 0, 20.5, 32, 1, 3.6, "wall"),
    ("WestWall", -15.5, 0, 1, 40, 3.6, "wall"),
    ("EastWall", 15.5, 0, 1, 40, 3.6, "wall"),
    ("HedgeSouth", -6, 9, 8, 1, WALL_HEIGHT, "wall"),
    ("HedgeEast", 7, 5, 1, 8, WALL_HEIGHT, "wall"),
    ("HedgeMiddle", 0, -3, 10, 1, WALL_HEIGHT, "wall"),
    ("HedgeWest", -10, -10, 1, 7, WALL_HEIGHT, "wall"),
    ("HedgeNorth", 8, -11, 6, 1, WALL_HEIGHT, "wall"),
]
PILLARS = [(-3, 14), (5, 13), (-11.5, 1.5), (-2, 4), (3, -10), (11.5, -4), (-4, -14.8), (5, -15.5)]

# name, x, z, range. Warm ward lamps (static point lights)
LAMPS = [
    ("Lamp1", 1, 10, 6.5),
    ("Lamp2", -10, 3.5, 6.5),
    ("Lamp3", 11, 3, 6.5),
    ("Lamp4", -1, -7, 6.5),
    ("Lamp5", 10.5, -8, 6.0),
    ("Lamp6", -8, -16.5, 6.0),
]
LAMP_HEIGHT = 3.0

WARD_STONE = (1.8, -19.3)
GOAL = (1.4, -18.4, 1.8)  # x, z, radius
PLAYER_START = (0, 17)

PATROLS = [
    [(-12, 11.5), (11, 11.5)],
    [(-7, 1), (5.5, 1), (5.5, -5), (-7, -5)],
    [(-6, -12.5), (11.5, -12.8), (11.5, -17.5), (-1, -17.5), (-1, -12.5)],
]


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
            "isVisible": name != "WizardModel",
        },
    }
    return scene(name, components)


def actor(name, pos, yaw, children=None, extra=None):
    components = {"TransformComponent": transform(pos, yaw)}
    if extra:
        components.update(extra)
    return scene(name, components, children, script=SCRIPTS + "/actor.lua")


# ---------------------------------------------------------------- obstacles and checks
def obstacles():
    """Axis aligned boxes (x, z, half x, half z) which block walking."""
    boxes = [(x, z, sx / 2, sz / 2) for _, x, z, sx, sz, _, _ in WALLS]
    boxes += [(x, z, 0.7, 0.7) for x, z in PILLARS]
    boxes += [(x, z, 0.15, 0.15) for _, x, z, _ in LAMPS]
    boxes.append((WARD_STONE[0], WARD_STONE[1], 0.4, 0.3))
    return boxes


def blocked(x, z, radius):
    for bx, bz, hx, hz in obstacles():
        dx = max(abs(x - bx) - hx, 0)
        dz = max(abs(z - bz) - hz, 0)
        if dx * dx + dz * dz < radius * radius:
            return True
    return False


def check_layout():
    for path in PATROLS:
        for i, (ax, az) in enumerate(path):
            bx, bz = path[(i + 1) % len(path)]
            steps = int(math.hypot(bx - ax, bz - az) * 10) + 1
            for s in range(steps + 1):
                x, z = ax + (bx - ax) * s / steps, az + (bz - az) * s / steps
                assert not blocked(x, z, 0.45), "patrol crosses an obstacle at (%.1f, %.1f)" % (x, z)
    assert not blocked(PLAYER_START[0], PLAYER_START[1], 0.5), "player starts inside an obstacle"
    assert not blocked(GOAL[0], GOAL[1], 0.4), "goal is blocked"


# ---------------------------------------------------------------- scene
def build_scene():
    Ids.next = 2
    LAMP_IDS.clear()
    LAMP_IDS.extend(Ids.take() for _ in LAMPS)
    children = []

    for lamp_id, (name, x, z, reach) in zip(LAMP_IDS, LAMPS):
        children.append(scene(name, {
            "TransformComponent": transform((x, LAMP_HEIGHT, z)),
            "StaticPointLightComponent": {
                "diffuseColor": color(1.0, 0.62, 0.25),
                "ambientColor": color(0.10, 0.05, 0.01),
                "diffuseIntensity": 3.5,
                "attConst": 0.5,
                "attLin": 0.3,
                "attQuad": 0.12,
                "range": reach,
            },
        }, scene_id=lamp_id))
        children.append(cube(name + "Post", (x, 1.35, z), (0.14, 2.7, 0.14), "iron"))
        children.append(cube(name + "Glass", (x, LAMP_HEIGHT, z), (0.3, 0.4, 0.3), "lampglass", shadows=False))

    children.append(cube("Floor", (0, -0.1, 0), (2 * HALF_X + 2, 0.2, 2 * HALF_Z + 2), "floor", shadows=False))
    for name, x, z, sx, sz, height, material in WALLS:
        children.append(cube(name, (x, height / 2, z), (sx, height, sz), material, solid=True))
    for i, (x, z) in enumerate(PILLARS):
        children.append(cube("Pillar%d" % (i + 1), (x, 1.5, z), (1.4, 3.0, 1.4), "pillar", solid=True))

    children.append(cube("StudyDoor", (0, 1.6, -19.95), (2.8, 3.2, 0.15), "door"))
    children.append(cube("WardStone", (WARD_STONE[0], 0.6, WARD_STONE[1]), (0.8, 1.2, 0.6), "wardstone",
                         solid=True, shadows=False))
    children.append(scene("WardGlow", {
        "TransformComponent": transform((WARD_STONE[0], 1.6, WARD_STONE[1] + 0.6)),
        "PointLightComponent": {
            "diffuseColor": color(0.35, 0.85, 1.0),
            "ambientColor": color(0.0, 0.0, 0.0),
            "diffuseIntensity": 1.6,
            "attConst": 0.6,
            "attLin": 0.5,
            "attQuad": 0.2,
            "range": 4.0,
        },
    }))

    start = (PLAYER_START[0], 0, PLAYER_START[1])
    children.append(actor("Player", start, 0.0, [character("PlayerModel", PLAYER_MATERIAL)], {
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

    for i, path in enumerate(PATROLS):
        name = "Warden%d" % (i + 1)
        (x, z), (nx, nz) = path[0], path[1]
        lantern = actor(name + "Lantern", (0.25, 1.35, -0.45), 0.0)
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
        model = character(name + "Model", MATERIALS + "/warden.anim.rmat")
        model["entity"]["script"] = {"path": SCRIPTS + "/actor.lua", "overrides": {}}
        children.append(actor(name, (x, 0, z), yaw_to(nx - x, nz - z), [model, lantern]))

    wizard_model = character("WizardModel", MATERIALS + "/wizard.anim.rmat")
    wizard_model["entity"]["script"] = {"path": SCRIPTS + "/actor.lua", "overrides": {}}
    children.append(actor("Wizard", (0, 0, -18.7), math.pi, [wizard_model]))
    # The player's model is driven by script too
    for child in children:
        if child["name"] == "Player":
            child["children"][0]["entity"]["script"] = {"path": SCRIPTS + "/actor.lua", "overrides": {}}

    camera_id = Ids.take()
    camera = actor("Camera", (0, 3.0, 22), 0.0, extra={
        "CameraComponent": {"fov": 0.9, "near": 0.1, "far": 120.0, "aspectRatio": {"x": 16.0, "y": 9.0}},
    })
    camera["ID"] = camera_id
    camera["entity"]["components"]["TransformComponent"] = transform((0, 3.0, 19.8), 0.0, -0.25)
    children.append(camera)

    # Moonlight falls towards +x, -y, -z so the faces the camera usually sees are lit
    fx, fy, fz = 0.4, -0.8, -0.45
    length = math.sqrt(fx * fx + fy * fy + fz * fz)
    moon = transform((0, 10, 0), yaw_to(fx, fz), math.asin(fy / length))
    children.append(scene("Moonlight", {
        "TransformComponent": moon,
        "DirectionalLightComponent": {
            "diffuseColor": color(0.42, 0.52, 0.85),
            "ambientColor": color(0.09, 0.11, 0.20),
            "diffuseIntensity": 0.45,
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

    level = scene("raid", {"TransformComponent": transform()}, children, script=SCRIPTS + "/raid.lua")
    level["sceneFile"] = SCENE_PATH
    level["settings"]["camera"] = camera_id
    level["settings"]["inputSchemes"] = {"Raid": {"active": True, "bools": input_bindings(), "floats": []}}
    level["settings"]["startScheme"] = "Raid"
    return level


def input_bindings():
    """Keyboard bindings, shared with game/game.app.json. Codes are gainput::Key values."""
    keys = [
        ("RaidForward", 87), ("RaidLeft", 65), ("RaidBack", 83), ("RaidRight", 68),
        ("RaidRun", 129), ("RaidRunRight", 137), ("RaidStrike", 69), ("RaidRestart", 82),
        ("RaidEscape", 0), ("RaidConfirm", 127), ("RaidSpace", 32),
        ("RaidChoice1", 49), ("RaidChoice2", 50),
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


def level_lua():
    def row(values):
        return "{ " + ", ".join("%g" % v for v in values) + " }"

    lights = [(x, LAMP_HEIGHT, z, reach) for _, x, z, reach in LAMPS]
    lights.append((WARD_STONE[0], 1.6, WARD_STONE[1] + 0.6, 4.0))
    out = ["-- Generated by game/stealth/tools/build_level.py. Do not edit by hand.", "return {"]
    out.append("\t-- x, z, half x, half z")
    out.append("\tobstacles = {")
    out += ["\t\t%s," % row(b) for b in obstacles()]
    out.append("\t},")
    out.append("\t-- x, y, z, range")
    out.append("\tlamps = {")
    out += ["\t\t%s," % row(light) for light in lights]
    out.append("\t},")
    out.append("\tpatrols = {")
    out += ["\t\t{ %s }," % ", ".join(row(p) for p in path) for path in PATROLS]
    out.append("\t},")
    out.append("\tstart = %s," % row(PLAYER_START))
    out.append("\t-- x, z, radius")
    out.append("\tgoal = %s," % row(GOAL))
    out.append("}")
    return "\n".join(out) + "\n"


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


def main():
    check_layout()
    write(TEXTURES + "/floor.png", floor_png())
    write(TEXTURES + "/night.dds", night_dds())
    materials = {
        "floor": basic_material((0.42, 0.44, 0.52), diffuse=TEXTURES + "/floor.png"),
        "wall": basic_material((0.36, 0.35, 0.40)),
        "pillar": basic_material((0.50, 0.48, 0.52)),
        "iron": basic_material((0.12, 0.11, 0.12)),
        "door": basic_material((0.30, 0.17, 0.08)),
        "lampglass": basic_material((1.0, 0.72, 0.35), lit=False),
        "wardstone": basic_material((0.35, 0.80, 0.95), lit=False),
    }
    for name, material in materials.items():
        write_json("%s/%s.basic.rmat" % (MATERIALS, name), material)
    write_json(MATERIALS + "/warden.anim.rmat", anim_material((0.45, 0.85, 0.75)))
    write_json(MATERIALS + "/wizard.anim.rmat", anim_material((0.75, 0.35, 1.0)))
    write_json(MATERIALS + "/night.sky.rmat", {"sky": TEXTURES + "/night.dds"})
    write(SCRIPTS + "/level.lua", level_lua())
    write_json(SCENE_PATH, build_scene())
    print("Wrote %s with %d scenes" % (SCENE_PATH, Ids.next - 1))


if __name__ == "__main__":
    main()
