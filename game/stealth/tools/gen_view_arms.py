"""Makes the first-person arms of battle/hand.lua: long, slender, clawed hands with a brass wrist band, a
leather bracer and her red sash. Original geometry, rigged with three joints a finger, and its painted
texture in the palette of the opening cinematic's cut-outs. Standard library only.

Run from anywhere: python game/stealth/tools/gen_view_arms.py
writes game/stealth/models/view_arm_left.gltf, view_arm_right.gltf and view_arm.png.

The arm is built as the player sees it at rest: the forearm up +y from the elbow, the palm facing -z
(away), so that the left thumb is on +x. The engine mirrors z on loading, so the files are written
mirrored. One UV unit is METRES metres on every piece, which keeps the card grain and hatching of
ink_pixel_shader.hlsl even.
"""
import base64
import json
import math
import os
import random
import struct
import zlib

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "models")
METRES = 0.8
SIZE = 1024

WRIST = 0.30
FINGERS = ["Thumb", "Index", "Middle", "Ring", "Pinky"]
# base (x towards the thumb, y, z), direction, lengths of the three bones, thickness
HAND = {
    "Thumb": ((0.020, 0.312, -0.004), (0.66, 0.70, -0.27), (0.050, 0.043, 0.036), 1.18),
    "Index": ((0.025, 0.378, 0.0), (0.10, 1.0, 0.0), (0.056, 0.047, 0.038), 1.0),
    "Middle": ((0.008, 0.387, 0.0), (0.02, 1.0, 0.0), (0.061, 0.051, 0.041), 1.0),
    "Ring": ((-0.010, 0.382, 0.0), (-0.06, 1.0, 0.0), (0.057, 0.048, 0.039), 0.96),
    "Pinky": ((-0.026, 0.370, 0.0), (-0.15, 1.0, 0.0), (0.046, 0.039, 0.033), 0.86),
}
# atlas columns, in UV units: where each piece's texture lies
SKIN_U, FINGER_U, NAIL_U = 0.0, 0.32, 0.72
FINGER_W = 0.075


def add(a, b):
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def mul(a, k):
    return (a[0] * k, a[1] * k, a[2] * k)


def sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def norm(a):
    length = math.sqrt(dot(a, a)) or 1.0
    return mul(a, 1.0 / length)


class Mesh:
    def __init__(self, side):
        self.side = side  # 1 the left hand, -1 the right
        self.points, self.uvs, self.weights, self.faces = [], [], [], []

    def mirror(self, p):
        return (p[0] * self.side, p[1], p[2])

    def vertex(self, p, uv, weights):
        self.points.append(self.mirror(p))
        self.uvs.append(uv)
        self.weights.append(weights)
        return len(self.points) - 1

    def triangle(self, a, b, c, outward):
        pa, pb, pc = (self.points[i] for i in (a, b, c))
        if dot(cross(sub(pb, pa), sub(pc, pa)), self.mirror(outward)) < 0:
            b, c = c, b
        self.faces.append((a, b, c))

    def tube(self, rings, sides, uv, close=(True, True), phase=0.0):
        """rings: (centre, across, thick, rx, rz, weights, v). uv: (u of the column, its width).
        rz may be a function of the angle and x, to raise tendons and knuckles."""
        column, width = uv
        previous = None
        for index, (c, ex, ez, rx, rz, weights, v) in enumerate(rings):
            loop = []
            for k in range(sides + 1):
                a = phase + k * 2 * math.pi / sides
                x = math.cos(a) * rx
                z = math.sin(a) * (rz(a, x) if callable(rz) else rz)
                p = add(c, add(mul(ex, x), mul(ez, z)))
                loop.append(self.vertex(p, (column + width * k / sides, v), weights))
            if previous:
                middle = mul(add(c, previous[1]), 0.5)
                for k in range(sides):
                    quad = (previous[0][k], previous[0][k + 1], loop[k + 1], loop[k])
                    centre = (0.0, 0.0, 0.0)
                    for i in quad:
                        centre = add(centre, mul(self.mirror(self.points[i]), 0.25))
                    out = sub(centre, middle)
                    self.triangle(quad[0], quad[1], quad[2], out)
                    self.triangle(quad[0], quad[2], quad[3], out)
            previous = (loop, c)
            end = 0 if index == 0 else 1 if index == len(rings) - 1 else None
            if end is not None and close[end]:
                other = rings[1 if end == 0 else index - 1][0]
                out = norm(sub(c, other))
                tip = self.vertex(add(c, mul(out, 0.001)), (column + width / 2, v), weights)
                for k in range(sides):
                    self.triangle(loop[k], loop[k + 1], tip, out)

    def normals(self):
        total = {}
        key = [tuple(round(x, 6) for x in p) for p in self.points]
        for a, b, c in self.faces:
            n = cross(sub(self.points[b], self.points[a]), sub(self.points[c], self.points[a]))
            for i in (a, b, c):
                total[key[i]] = add(total.get(key[i], (0.0, 0.0, 0.0)), n)
        return [norm(total.get(k, (0.0, 0.0, 1.0))) for k in key]


X, Z = (1.0, 0.0, 0.0), (0.0, 0.0, 1.0)


def skin_v(y):
    return (0.46 - y) / METRES


def arm_weights(y):
    t = max(0.0, min(1.0, (y - (WRIST - 0.018)) / 0.036))
    return [("ForeArm", 1 - t), ("Hand", t)]


# height, half width, half thickness
ARM = [(-0.25, 0.046, 0.042), (-0.08, 0.040, 0.035), (0.06, 0.036, 0.029), (0.16, 0.028, 0.021),
       (0.24, 0.021, 0.0145), (0.285, 0.018, 0.0118), (0.302, 0.0185, 0.0122), (0.315, 0.022, 0.0122),
       (0.335, 0.030, 0.0125), (0.355, 0.0345, 0.012), (0.372, 0.037, 0.0118), (0.386, 0.033, 0.0095),
       (0.396, 0.020, 0.005)]


def arm_size(y):
    for (y0, w0, t0), (y1, w1, t1) in zip(ARM, ARM[1:]):
        if y0 <= y <= y1:
            k = (y - y0) / (y1 - y0)
            return w0 + (w1 - w0) * k, t0 + (t1 - t0) * k
    return ARM[-1][1], ARM[-1][2]


def arm(mesh):
    def tendons(y, thick):
        def rz(a, x):
            if math.sin(a) <= 0:
                return thick
            # the four tendons fan from the wrist to the knuckles, hard ridges on the back
            fan = max(0.0, min(1.0, (y - 0.27) / 0.11))
            rise = 0.0
            for name in FINGERS[1:]:
                at = HAND[name][0][0] * (0.3 + 0.7 * fan)
                rise = max(rise, 1 - abs(x - at) / 0.0055)
            strength = 0.0034 * max(0.0, min(1.0, (y - 0.19) / 0.08))
            if y > 0.37:
                strength *= 1.5  # the knuckles themselves
            return thick + strength * rise / max(math.sin(a), 0.5)
        return rz

    rings = [((0.0, y, 0.0), X, Z, w, tendons(y, t), arm_weights(y), skin_v(y)) for y, w, t in ARM]
    mesh.tube(rings, 28, (SKIN_U, 0.30))
    # the knob of the wrist bone, on the little finger's side
    knob = [((-0.0165, y, 0.003), X, Z, r, r, arm_weights(y), skin_v(y))
            for y, r in ((0.268, 0.002), (0.28, 0.0068), (0.29, 0.0072), (0.30, 0.002))]
    mesh.tube(knob, 7, (SKIN_U, 0.05))


def finger(mesh, name, column):
    base, direction, lengths, thick = HAND[name]
    d = norm(direction)
    ex = norm(cross(d, Z))
    if ex[0] < 0:
        ex = mul(ex, -1)
    ez = norm(cross(ex, d))
    if ez[2] < 0:
        ez = mul(ez, -1)
    bones = ["Hand"] + ["Hand%s%d" % (name, j) for j in (1, 2, 3)]
    knuckle = (0.0100, 0.0092, 0.0080)
    shaft = (0.0062, 0.0054, 0.0044)
    profile = [(-0.022, 0.0075, [("Hand", 1.0)])]  # distance from the base, radius, weights
    at = 0.0
    for j, length in enumerate(lengths):
        before, own = bones[j], bones[j + 1]
        profile.append((at - 0.006, knuckle[j] * 0.88, [(before, 0.8), (own, 0.2)]))
        profile.append((at, knuckle[j], [(before, 0.5), (own, 0.5)]))
        profile.append((at + 0.006, knuckle[j] * 0.86, [(before, 0.15), (own, 0.85)]))
        profile.append((at + length * 0.36, shaft[j], [(own, 1.0)]))
        profile.append((at + length * 0.66, shaft[j] * 1.02, [(own, 1.0)]))
        at += length
    profile.append((at - 0.007, 0.0052, [(bones[3], 1.0)]))
    profile.append((at, 0.0034, [(bones[3], 1.0)]))

    def knuckled(r):
        # knobbly: the joints stick out on the back
        return lambda a, x: r * (1.22 if math.sin(a) > 0.3 and r > 0.0078 else 0.92)

    rings = [(add(base, mul(d, s)), ex, ez, r * thick, knuckled(r * thick), w, max(0.0, s + 0.03) / METRES)
             for s, r, w in profile]
    mesh.tube(rings, 8, (column, FINGER_W * 0.9), phase=math.pi / 8)

    # the claw: as long as the last bone and more, hooking towards the palm
    start = add(base, mul(d, at - 0.014))
    length = 0.052 * (0.85 + 0.15 * thick)
    claw = []
    for i in range(8):
        k = i / 7.0
        c = add(start, add(mul(d, length * k), mul(ez, 0.0042 + 0.0035 * math.sin(math.pi * k) - 0.019 * k * k)))
        r = 0.0056 * (1 - k) ** 0.7 * (0.75 + 0.25 * min(1.0, k * 4)) + 0.00015
        claw.append((c, ex, ez, r * thick, r * 0.8 * thick, [(bones[3], 1.0)], 0.01 + k * 0.08))
    mesh.tube(claw, 7, (NAIL_U, 0.06))


def band(mesh, y0, y1, grow, column, width, v0, jag=0.0, sides=20, slant=0.0):
    """A wrap around the arm from y0 to y1, its upper edge cut into points."""
    rings = []
    steps = max(2, int((y1 - y0) / 0.035) + 1)
    for i in range(steps + 1):
        y = y0 + (y1 - y0) * i / steps
        w, t = arm_size(y)
        edge = jag if i == steps else -jag * 0.6 if i == 0 else 0.0
        lift = 1.05 if i in (0, steps) else 1.0
        rings.append((y, (w + grow) * lift, (t + grow) * lift, edge, v0 + (y1 - y) / METRES))
    loops = []
    for y, rx, rz, edge, v in rings:
        loop = []
        for k in range(sides + 1):
            a = k * 2 * math.pi / sides
            x = math.cos(a) * rx
            z = math.sin(a) * rz
            yy = y + edge * (1 if k % 2 else 0) + slant * math.cos(a)
            loop.append(mesh.vertex((x, yy, z), (column + width * k / sides, v), arm_weights(y)))
        loops.append(loop)
    for low, high in zip(loops, loops[1:]):
        for k in range(sides):
            a = (k + 0.5) * 2 * math.pi / sides
            out = (math.cos(a), 0.0, math.sin(a))
            mesh.triangle(low[k], low[k + 1], high[k + 1], out)
            mesh.triangle(low[k], high[k + 1], high[k], out)


def stud(mesh, centre, r, uv, weights):
    points = [add(centre, (r, 0, 0)), add(centre, (0, r, 0)), add(centre, (-r, 0, 0)), add(centre, (0, -r, 0))]
    apex = add(centre, (0, 0, r * 0.9))
    for i in range(4):
        a = mesh.vertex(points[i], uv, weights)
        b = mesh.vertex(points[(i + 1) % 4], uv, weights)
        c = mesh.vertex(apex, (uv[0] + 0.01, uv[1]), weights)
        mesh.triangle(a, b, c, add(sub(mul(add(points[i], points[(i + 1) % 4]), 0.5), centre), (0, 0, r)))


def gear(mesh):
    # the bracer up to the middle of the forearm, ending in points, and two straps on it
    band(mesh, -0.25, 0.150, 0.0042, 0.65, 0.34, 0.30, jag=0.035, sides=22)
    band(mesh, 0.085, 0.100, 0.0072, 0.72, 0.2, 0.12, sides=22)
    band(mesh, 0.030, 0.042, 0.0072, 0.72, 0.2, 0.12, sides=22)
    # the brass wrist band with its studs
    band(mesh, 0.262, 0.279, 0.0034, 0.72, 0.2, 0.12, sides=20)
    for x in (-0.011, 0.0, 0.011):
        w, t = arm_size(0.2705)
        stud(mesh, (x, 0.2705, (t + 0.0034) * math.sqrt(max(0.0, 1 - (x / (w + 0.0034)) ** 2))), 0.0046,
             (0.74, 0.14), [("ForeArm", 1.0)])
    # her red sash wound round the arm, and its torn tail
    for y0, slant in ((0.158, 0.012), (0.182, -0.010), (0.204, 0.008)):
        band(mesh, y0, y0 + 0.028, 0.0058, 0.32, 0.30, 0.30, jag=0.006, sides=20, slant=slant)
    top, low = [], []
    path = [(-0.030, 0.19, 0.014), (-0.052, 0.14, 0.012), (-0.060, 0.08, 0.02), (-0.078, 0.02, 0.016),
            (-0.082, -0.05, 0.02)]
    for i, (x, y, z) in enumerate(path):
        wide = 0.020 * (1 - i / len(path)) + 0.004
        v = 0.50 + i * 0.06
        top.append(mesh.vertex((x - wide, y + wide * 0.6, z), (0.33, v), [("ForeArm", 1.0)]))
        low.append(mesh.vertex((x + wide, y - wide * 0.6, z), (0.39, v), [("ForeArm", 1.0)]))
    for i in range(len(path) - 1):
        for out in ((0, 0, 1), (0, 0, -1)):
            mesh.triangle(top[i], low[i], low[i + 1], out)
            mesh.triangle(top[i], low[i + 1], top[i + 1], out)


def bones(side):
    """name, parent, position in the rest pose"""
    out = [("ForeArm", None, (0.0, 0.0, 0.0)), ("Hand", "ForeArm", (0.0, WRIST, 0.0))]
    for name in FINGERS:
        base, direction, lengths, _ = HAND[name]
        d = norm(direction)
        parent, at = "Hand", 0.0
        # the fourth is the tip, carrying no skin
        for j in range(4):
            bone = "Hand%s%d" % (name, j + 1)
            out.append((bone, parent, add(base, mul(d, at))))
            parent = bone
            if j < 3:
                at += lengths[j]
    return [(n, p, (q[0] * side, q[1], q[2])) for n, p, q in out]


def gltf(path, mesh):
    joints = bones(mesh.side)
    index = {name: i for i, (name, _, _) in enumerate(joints)}
    flip = lambda p: (p[0], p[1], -p[2])
    data = bytearray()
    views, accessors = [], []

    def store(values, fmt, component, kind, bounds=False):
        offset = len(data)
        for v in values:
            data.extend(struct.pack("<" + fmt, *v))
        views.append({"buffer": 0, "byteOffset": offset, "byteLength": len(data) - offset})
        while len(data) % 4:
            data.append(0)
        a = {"bufferView": len(views) - 1, "componentType": component, "count": len(values), "type": kind}
        if bounds:
            a["min"] = [min(v[i] for v in values) for i in range(len(values[0]))]
            a["max"] = [max(v[i] for v in values) for i in range(len(values[0]))]
        accessors.append(a)
        return len(accessors) - 1

    skin_joints, skin_weights = [], []
    for weights in mesh.weights:
        pairs = [(index[n], w) for n, w in weights if w > 0.0][:4]
        pairs += [(0, 0.0)] * (4 - len(pairs))
        skin_joints.append(tuple(i for i, _ in pairs))
        skin_weights.append(tuple(w for _, w in pairs))
    position = store([flip(p) for p in mesh.points], "3f", 5126, "VEC3", True)
    normal = store([flip(n) for n in mesh.normals()], "3f", 5126, "VEC3")
    texture_at = store(mesh.uvs, "2f", 5126, "VEC2")
    joint = store(skin_joints, "4H", 5123, "VEC4")
    weight = store(skin_weights, "4f", 5126, "VEC4")
    # mirrored, so wound the other way round
    faces = store([(i,) for a, b, c in mesh.faces for i in (a, c, b)], "I", 5125, "SCALAR")
    inverse = store([(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -p[0], -p[1], p[2], 1) for _, _, p in joints],
                    "16f", 5126, "MAT4")
    # the loader wants a clip; this one holds the elbow still
    times = store([(0.0,), (1.0,)], "f", 5126, "SCALAR", True)
    still = store([(0.0, 0.0, 0.0), (0.0, 0.0, 0.0)], "3f", 5126, "VEC3")

    world = {n: flip(p) for n, _, p in joints}
    nodes = []
    for name, parent, _ in joints:
        node = {"name": name, "translation": list(sub(world[name], world[parent]) if parent else world[name])}
        children = [index[n] for n, p, _ in joints if p == name]
        if children:
            node["children"] = children
        nodes.append(node)
    nodes.append({"name": "Skin", "mesh": 0, "skin": 0})
    nodes.append({"name": "Armature", "children": [0, len(joints)]})
    doc = {
        "asset": {"version": "2.0", "generator": "gen_view_arms.py"},
        "scene": 0,
        "scenes": [{"nodes": [len(joints) + 1]}],
        "nodes": nodes,
        "meshes": [{"primitives": [{"attributes": {"POSITION": position, "NORMAL": normal, "TEXCOORD_0": texture_at,
                                                   "JOINTS_0": joint, "WEIGHTS_0": weight},
                                    "indices": faces, "material": 0}]}],
        "materials": [{"name": "DefaultMaterial"}],
        "skins": [{"joints": list(range(len(joints))), "inverseBindMatrices": inverse}],
        "animations": [{"name": "idle", "samplers": [{"input": times, "output": still}],
                        "channels": [{"sampler": 0, "target": {"node": 0, "path": "translation"}}]}],
        "accessors": accessors,
        "bufferViews": views,
        "buffers": [{"byteLength": len(data),
                     "uri": "data:application/octet-stream;base64," + base64.b64encode(bytes(data)).decode()}],
    }
    with open(path, "w", newline="\n") as f:
        json.dump(doc, f, separators=(",", ":"))


# Texture ------------------------------------------------------------------------
# The paper colours of tools/gen_opening_art.py; the card's grain, dots and hatching are the shader's

INK, PLUM, BONE, AMBER = (15, 12, 16), (48, 26, 46), (232, 222, 200), (255, 176, 46)
ROSE, WINE, SAND = (255, 77, 109), (112, 24, 48), (201, 169, 122)
# the paper hand of the cinematic, lit
SKIN = (178, 146, 140)


def texture(path):
    px = [list(SKIN) for _ in range(SIZE * SIZE)]
    rng = random.Random(11)

    def rect(u0, v0, u1, v1, colour):
        for j in range(int(v0 * SIZE), min(SIZE, int(v1 * SIZE))):
            for i in range(int(u0 * SIZE), min(SIZE, int(u1 * SIZE))):
                px[j * SIZE + i] = list(colour(i / SIZE, j / SIZE) if callable(colour) else colour)

    def line(points, width, colour, alpha=1.0):
        for (x0, y0), (x1, y1) in zip(points, points[1:]):
            x0, y0, x1, y1 = x0 * SIZE, y0 * SIZE, x1 * SIZE, y1 * SIZE
            dx, dy = x1 - x0, y1 - y0
            for j in range(max(0, int(min(y0, y1) - width)), min(SIZE, int(max(y0, y1) + width + 1))):
                for i in range(max(0, int(min(x0, x1) - width)), min(SIZE, int(max(x0, x1) + width + 1))):
                    t = max(0.0, min(1.0, ((i - x0) * dx + (j - y0) * dy) / (dx * dx + dy * dy or 1e-6)))
                    a = max(0.0, min(1.0, width / 2 + 0.5 - math.hypot(i - x0 - dx * t, j - y0 - dy * t))) * alpha
                    if a > 0:
                        p = px[j * SIZE + i]
                        px[j * SIZE + i] = [p[k] + (colour[k] - p[k]) * a for k in range(3)]

    mix = lambda a, b, t: [a[k] + (b[k] - a[k]) * max(0.0, min(1.0, t)) for k in range(3)]
    dusk = (120, 74, 92)

    # the arm darkens towards the elbow, as the cut-outs' gradients do
    rect(0.0, 0.0, 0.31, 1.0, lambda u, v: mix(SKIN, dusk, (v - 0.14) / 0.3))
    # veins and sinews; u 0.075 is the middle of the back of the arm
    for start in (0.045, 0.078, 0.108):
        points, u = [], start
        for i in range(14):
            v = skin_v(0.375) + i * (skin_v(0.12) - skin_v(0.375)) / 13
            u += rng.uniform(-0.007, 0.007)
            points.append((u, v))
        line(points, 3.0, WINE, 0.75)
        line(points[4:8] + [(points[7][0] + 0.02, points[7][1] + 0.04)], 2.0, WINE, 0.6)

    # fingers: creases at each joint, darkening to the claw
    for i, name in enumerate(FINGERS):
        u0 = FINGER_U + i * FINGER_W
        lengths = HAND[name][2]
        total = sum(lengths)
        rect(u0, 0.0, u0 + FINGER_W, 0.28, lambda u, v: mix(SKIN, PLUM, ((v * METRES - 0.03) / total - 0.6) / 0.4))
        at = 0.03
        for length in lengths:
            for offset in (-0.0035, 0.001, 0.005):
                v = (at + offset) / METRES
                middle = u0 + FINGER_W * 0.9 * (0.25 + 1.0 / 16)
                wide = FINGER_W * (0.22 if offset else 0.3)
                line([(middle - wide, v - 0.002), (middle, v + 0.001), (middle + wide, v - 0.002)], 2.4, INK, 0.8)
            at += length

    rect(NAIL_U, 0.0, NAIL_U + 0.07, 0.11, lambda u, v: mix(WINE, INK, (v - 0.02) / 0.06))
    line([(NAIL_U + 0.016, 0.02), (NAIL_U + 0.018, 0.075)], 3.0, ROSE, 0.9)

    # brass: sand paper scraps with amber scratches
    rect(0.72, 0.115, 0.93, 0.19, SAND)
    for _ in range(70):
        u, v = rng.uniform(0.72, 0.92), rng.uniform(0.12, 0.18)
        line([(u, v), (u + rng.uniform(0.004, 0.014), v + rng.uniform(-0.003, 0.003))], 1.8,
             rng.choice((WINE, AMBER, BONE)), 0.9)

    # plum leather, stitched in bone
    rect(0.645, 0.28, 1.0, 1.0, (82, 42, 70))
    for u in (0.655, 0.775, 0.835, 0.98):
        v = 0.3
        while v < 0.98:
            line([(u, v), (u, v + 0.011)], 2.8, SAND, 0.9)
            v += 0.022
    for _ in range(160):
        u, v = rng.uniform(0.66, 0.98), rng.uniform(0.3, 0.98)
        line([(u, v), (u + rng.uniform(-0.01, 0.01), v + rng.uniform(-0.012, 0.012))], 1.6, INK, 0.8)

    # the red sash, creased along its winding
    rect(0.315, 0.29, 0.63, 0.85, (188, 40, 66))
    for _ in range(90):
        u, v = rng.uniform(0.32, 0.60), rng.uniform(0.30, 0.82)
        line([(u, v), (u + rng.uniform(0.01, 0.04), v + rng.uniform(-0.008, 0.008))], rng.uniform(1.5, 3.5),
             rng.choice((WINE, ROSE)), 0.85)

    raw = bytearray()
    for y in range(SIZE):
        raw.append(0)
        for x in range(SIZE):
            raw += bytes(int(max(0, min(255, c))) for c in px[y * SIZE + x])

    def chunk(tag, body):
        return struct.pack(">I", len(body)) + tag + body + struct.pack(">I", zlib.crc32(tag + body) & 0xFFFFFFFF)

    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))


def main():
    os.makedirs(OUT, exist_ok=True)
    for name, side in (("left", 1), ("right", -1)):
        mesh = Mesh(side)
        arm(mesh)
        for i, finger_name in enumerate(FINGERS):
            finger(mesh, finger_name, FINGER_U + i * FINGER_W)
        gear(mesh)
        gltf(os.path.join(OUT, "view_arm_%s.gltf" % name), mesh)
        print(name, len(mesh.points), "vertices", len(mesh.faces), "triangles")
    texture(os.path.join(OUT, "view_arm.png"))
    print("written to", os.path.normpath(OUT))


if __name__ == "__main__":
    main()
