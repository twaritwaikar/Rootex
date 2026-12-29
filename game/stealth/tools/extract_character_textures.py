"""Unpacks the textures embedded in the Mixamo characters and writes their materials.

The engine can't read embedded textures. For every game/assets/models/characters/<name>/<name>.fbx this
writes textures/ next to it and game/assets/materials/<name>/<material>.anim.rmat, which the engine picks
up instead of making untextured ones. Everything written is under game/assets, so it stays local.
"""
import glob
import json
import os
import struct
import zlib

# Outline light which keeps each kind readable against the night: wardens green, the others by colour
RIMS = {"castle_guard": (0.3, 1.0, 0.72, 0.4), "paladin": (0.3, 1.0, 0.72, 0.4), "nightshade": (1.0, 0.55, 0.9, 0.45),
        "vampire": (1.0, 0.3, 0.3, 0.5), "ganfaul": (1.0, 0.35, 0.25, 0.55), "warrok": (0.45, 0.85, 1.0, 0.5)}
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))


def parse(data):
    big = struct.unpack_from("<I", data, 23)[0] >= 7500

    def node(o):
        if big:
            end, count, _ = struct.unpack_from("<QQQ", data, o)
            o += 24
        else:
            end, count, _ = struct.unpack_from("<III", data, o)
            o += 12
        length = data[o]
        o += 1
        name = data[o:o + length].decode("latin1")
        o += length
        if end == 0:
            return None, o
        props = []
        for _ in range(count):
            kind = chr(data[o])
            o += 1
            if kind in "YCIFDL":
                form = {"Y": "<h", "C": "<?", "I": "<i", "F": "<f", "D": "<d", "L": "<q"}[kind]
                props.append(struct.unpack_from(form, data, o)[0])
                o += struct.calcsize(form)
            elif kind in "SR":
                size = struct.unpack_from("<I", data, o)[0]
                props.append(data[o + 4:o + 4 + size])
                o += 4 + size
            else:
                size = struct.unpack_from("<III", data, o)[2]
                props.append(None)
                o += 12 + size
        children = []
        while o < end:
            child, o = node(o)
            if child is None:
                break
            children.append(child)
        return (name, props, children), end

    o, top = 27, []
    while o < len(data):
        found, o = node(o)
        if found is None:
            break
        top.append(found)
    return top


def child(node, name):
    return next((c for c in node[2] if c[0] == name), None)


def text(value):
    return value.split(b"\0")[0].decode("utf-8", "replace")


def extract(path):
    stem = os.path.basename(path)[:-4]
    with open(path, "rb") as f:
        top = parse(f.read())
    objects = next(n for n in top if n[0] == "Objects")
    links = [c[1] for n in top if n[0] == "Connections" for c in n[2]]
    videos, textures, materials = {}, {}, {}
    folder = os.path.join(os.path.dirname(path), "textures")
    for node in objects[2]:
        key = node[1][0]
        if node[0] == "Video":
            content, filename = child(node, "Content"), child(node, "RelativeFilename")
            if content and content[1] and content[1][0] and filename:
                name = os.path.basename(text(filename[1][0]).replace("\\", "/"))
                os.makedirs(folder, exist_ok=True)
                with open(os.path.join(folder, name), "wb") as out:
                    out.write(content[1][0])
                videos[key] = name
        elif node[0] == "Texture":
            filename = child(node, "RelativeFilename")
            textures[key] = os.path.basename(text(filename[1][0]).replace("\\", "/")) if filename else None
        elif node[0] == "Material":
            materials[key] = text(node[1][1])

    for link in links:
        if link[1] in videos and link[2] in textures:
            textures[link[2]] = videos[link[1]]
    maps = {key: {} for key in materials}
    for link in links:
        if len(link) > 3 and link[1] in textures and link[2] in materials:
            maps[link[2]][text(link[3])] = textures[link[1]]

    def local(name):
        if name and os.path.exists(os.path.join(folder, name)):
            return "game/assets/models/characters/%s/textures/%s" % (stem, name)

    target = os.path.join(ROOT, "game/assets/materials", stem)
    os.makedirs(target, exist_ok=True)
    for key, name in materials.items():
        diffuse, normal = local(maps[key].get("DiffuseColor")), local(maps[key].get("NormalMap"))
        material = {"color": {"r": 1.15, "g": 1.15, "b": 1.15, "a": 1.0}, "isLit": 1, "specIntensity": 0.2,
                    "specPower": 60.0}
        if stem in RIMS:
            material["rim"] = dict(zip("rgba", RIMS[stem]))
        if diffuse:
            material["diffuse"] = diffuse
        if normal:
            material["normal"] = normal
            material["hasNormal"] = 1
        with open(os.path.join(target, name + ".anim.rmat"), "w") as out:
            json.dump(material, out, indent=4)
    print("%s: %d textures, materials %s" % (stem, len(videos), ", ".join(materials.values())))


if __name__ == "__main__":
    for found in sorted(glob.glob(os.path.join(ROOT, "game/assets/models/characters/*/*.fbx"))):
        extract(found)
