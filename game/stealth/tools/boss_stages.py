"""The bosses' own battle stages: paper cut-out sets built around who each boss is.

build_level.py writes the meshes (models/stages) and materials, adds each chapter's boss stage to its
scene, far enough outside the level that the two never meet, and puts its layout in the level's Lua data.
battle/stage.lua shows it for the boss fight: it folds up, moves, answers the second phase and folds away.

The hero fights facing north (-z) with the camera to the east (+x). So the great motif of each stage
stands north, behind the boss, and the second one west, behind the fighters in the wide shot. Nothing tall
comes within 11.5 m of the middle: the camera needs that room, and more for taller enemies.
"""
import math
import os
import random
import runpy
import struct
import zlib

_cut = runpy.run_path(os.path.join(os.path.dirname(os.path.abspath(__file__)), "cutouts.py"))
torn, bar, triangles, tree = _cut["torn"], _cut["bar"], _cut["triangles"], _cut["tree"]

# Unlit paper colours. Each stage keeps to the neutrals and its own two or three accents.
MATERIALS = {
    "stg_ink": (0.014, 0.010, 0.018),
    "stg_rim": (0.250, 0.200, 0.160),
    "stg_bone": (0.460, 0.400, 0.310),
    "stg_iron": (0.095, 0.085, 0.100),
    "stg_stone": (0.135, 0.165, 0.200),
    "stg_cyan": (0.180, 0.780, 0.880),
    "stg_cyan_deep": (0.018, 0.150, 0.190),
    "stg_violet": (0.560, 0.240, 0.860),
    "stg_violet_deep": (0.085, 0.030, 0.150),
    "stg_amber": (0.950, 0.580, 0.120),
    "stg_gold": (0.800, 0.540, 0.140),
    "stg_ember": (0.900, 0.230, 0.040),
    "stg_ash": (0.110, 0.092, 0.085),
    "stg_crimson": (0.520, 0.022, 0.070),
    "stg_wine": (0.120, 0.006, 0.026),
    "stg_pale": (0.600, 0.820, 0.920),
    "stg_white": (0.920, 0.930, 0.950),
}

# Lit surfaces: (texture, tint, repeats per metre, puddles/polish, shine)
SURFACES = {
    "stg_ward_floor": ("flagstone", (0.62, 0.74, 0.82), 0.24, 0.5, 0.2),
    "stg_ward_wall": ("carved", (0.80, 0.98, 1.10), 0.4, 0.0, 0.2),
    "stg_ysolde_floor": ("planks", (0.74, 0.60, 0.82), 0.32, 0.5, 0.3),
    "stg_ysolde_wall": ("books", (0.82, 0.68, 0.92), 1 / 2.4, 0.0, 0.2),
    "stg_tamsin_floor": ("cracked", (0.88, 0.72, 0.56), 0.22, 0.0, 0.15),
    "stg_tamsin_wall": ("rubble", (0.82, 0.66, 0.50), 0.36, 0.0, 0.1),
    "stg_balthazar_floor": ("marble", (0.62, 0.40, 0.44), 1 / 3.0, 0.9, 0.4),
    "stg_balthazar_wall": ("crystal", (0.66, 0.34, 0.42), 0.3, 0.2, 0.3),
}

FOLDER = "game/stealth/models/stages"


# ---------------------------------------------------------------- shapes (XY, foot at y = 0)
def ngon(cx, cy, rx, ry, n=14, turn=0.0):
    return [(cx + rx * math.cos(turn + i * math.tau / n), cy + ry * math.sin(turn + i * math.tau / n)) for i in range(n)]


def hoop(cx, cy, r0, r1, n=28, squash=1.0, start=0.0, sweep=math.tau):
    """A ring, or a part of one, as a strip of quads."""
    def at(r, i):
        a = start + sweep * i / n
        return (cx + r * math.cos(a), cy + r * math.sin(a) * squash)
    return [[at(r0, i), at(r1, i), at(r1, i + 1), at(r0, i + 1)] for i in range(n)]


def star(cx, cy, r_out, r_in, points=4, turn=math.pi / 2):
    return [(cx + (r_in if i % 2 else r_out) * math.cos(turn + i * math.pi / points),
             cy + (r_in if i % 2 else r_out) * math.sin(turn + i * math.pi / points)) for i in range(points * 2)]


def diamond(cx, cy, w, h):
    return [(cx, cy - h / 2), (cx + w / 2, cy), (cx, cy + h / 2), (cx - w / 2, cy)]


def line(a, b, w, w1=None):
    return bar(a, b, w, w if w1 is None else w1)


def grown(points, by):
    """The polygon pushed outwards by `by` metres: the pale torn edge behind a card."""
    n = len(points)
    turn = sum(points[i][0] * points[(i + 1) % n][1] - points[(i + 1) % n][0] * points[i][1] for i in range(n))
    way = 1.0 if turn > 0 else -1.0

    def normal(a, b):
        dx, dy = b[0] - a[0], b[1] - a[1]
        d = math.hypot(dx, dy) or 1e-6
        return way * dy / d, -way * dx / d

    out = []
    for i, p in enumerate(points):
        ax, ay = normal(points[i - 1], p)
        bx, by_ = normal(p, points[(i + 1) % n])
        mx, my = ax + bx, ay + by_
        m = math.hypot(mx, my) or 1e-6
        reach = by / max(m / 2, 0.5)
        out.append((p[0] + mx / m * reach, p[1] + my / m * reach))
    return out


def card(shape, material, rim=0.09):
    """A card with its pale edge, as two layers."""
    return [("stg_rim", [grown(shape, rim)], 0.0), (material, [shape], 0.03)]


def obj(polygons, z, flat):
    """Two sided. Flat ones lie on the floor (XY becomes X, -Z)."""
    lines = ["vn 0 1 0\nvn 0 -1 0" if flat else "vn 0 0 1\nvn 0 0 -1"]
    count = 0
    for polygon in polygons:
        for tri in triangles(polygon):
            for x, y in tri:
                lines.append("v %.3f %.3f %.3f" % ((x, z, -y) if flat else (x, y, z)))
                lines.append("vt %.3f %.3f" % (x, y))
            v = [count + 1, count + 2, count + 3]
            count += 3
            lines.append("f %d/%d/1 %d/%d/1 %d/%d/1" % (v[0], v[0], v[1], v[1], v[2], v[2]))
            lines.append("f %d/%d/2 %d/%d/2 %d/%d/2" % (v[2], v[2], v[1], v[1], v[0], v[0]))
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------- a stage
class Stage:
    def __init__(self, theme):
        self.theme = theme
        self.meshes = {}   # mesh file name -> (polygons, z, flat)
        self.pieces = []   # dicts: name, pos, yaw, parts [(mesh, material)], motion and its numbers
        self.boxes = []    # dicts: name, pos, size, yaw, material, motion
        self.lights = []   # (name, pos, rgb, intensity, range)
        self.rng = random.Random(sum(map(ord, theme)))

    def mesh(self, name, layers, flat=False):
        """layers: [(material, polygons, z)]. One mesh per material, shared by every piece of the same name."""
        parts = []
        for i, (material, polygons, z) in enumerate(layers):
            file = "%s_%s_%d" % (self.theme, name, i)
            self.meshes[file] = (polygons, z, flat)
            parts.append((file, material))
        return parts

    def add(self, parts, pos, yaw=None, motion="rise", delay=None, **extra):
        x, y, z = pos
        if yaw is None:
            yaw = math.atan2(-x, -z)  # the face towards the middle
        if delay is None:
            # from the back of the stage towards the front
            delay = round(max(0.0, min(0.7, (z + 16.0) / 45.0 + self.rng.uniform(0, 0.12))), 3)
        piece = dict(name="Set%d" % (len(self.pieces) + 1), pos=(x, y, z), yaw=yaw, parts=parts, motion=motion,
                     delay=delay)
        piece.update(extra)
        self.pieces.append(piece)
        return piece

    def decal(self, name, layers, y=0.012, motion="ground", delay=0.1, **extra):
        parts = self.mesh(name, [(m, polys, 0.0) for m, polys in layers], flat=True)
        return self.add(parts, (0, y, 0), yaw=0.0, motion=motion, delay=delay, **extra)

    def box(self, pos, size, material, yaw=0.0, delay=None):
        if delay is None:
            delay = round(max(0.0, min(0.6, (pos[2] + 18.0) / 55.0)), 3)
        self.boxes.append(dict(name="Block%d" % (len(self.boxes) + 1), pos=pos, size=size, yaw=yaw,
                               material=material, delay=delay))

    def light(self, pos, rgb, intensity, reach):
        self.lights.append(("StageLight%d" % (len(self.lights) + 1), pos, rgb, intensity, reach))

    def aside(self, first, degrees=-27.0):
        """Swings the pieces added since `first` round from due north. Straight behind the boss the great motif
        would be hidden by the boss and the command list; this puts it up and to their left."""
        turn = math.radians(degrees)
        c, n = math.cos(turn), math.sin(turn)
        for p in self.pieces[first:]:
            x, y, z = p["pos"]
            p["pos"] = (x * c - z * n, y, x * n + z * c)
            p["yaw"] -= turn

    def walls(self, material, radius, count, heights, thick=1.0, cap="stg_iron", skip=()):
        """A ring of blocks around the stage, which hides the level and gives the set a horizon."""
        width = math.tau * radius / count
        for i in range(count):
            if i in skip:
                continue
            a = math.tau * i / count
            x, z = at(a, radius)
            h = self.rng.uniform(*heights)
            self.box((x, h / 2, z), (width * 1.02, h, thick), material, yaw=-a)
            self.box((x, h + 0.08, z), (width * 1.04, 0.16, thick + 0.18), cap, yaw=-a)


def at(angle, radius):
    """angle in radians: 0 is north (behind the boss), a quarter turn east (the camera's side)."""
    return (radius * math.sin(angle), -radius * math.cos(angle))


def spot(degrees, radius, y=0.0):
    x, z = at(math.radians(degrees), radius)
    return (round(x, 3), y, round(z, 3))


def flames(s, name, inner, middle, outer):
    """Three tongues of paper fire, each with a flicker of its own."""
    def tongue(w, h, lean):
        return [(-w, 0), (-w * 1.15, h * 0.3), (-w * 0.45, h * 0.55), (-w * 0.5 + lean, h * 0.7), (lean, h),
                (w * 0.25, h * 0.6), (w * 0.8, h * 0.72), (w * 1.1, h * 0.28), (w, 0)]
    return [s.mesh(name + "a", [(outer, [tongue(0.42, 1.45, 0.14)], 0.0)]),
            s.mesh(name + "b", [(middle, [tongue(0.29, 1.05, -0.1)], 0.03)]),
            s.mesh(name + "c", [(inner, [tongue(0.15, 0.62, 0.05)], 0.06)])]


# ---------------------------------------------------------------- the Waking Ward: a stone circle
def waking_ward():
    """Ysolde's ward stone, woken: standing stones, turning rune rings and one great eye."""
    s = Stage("ward")
    rng = s.rng

    def rune(cx, cy, size):
        """A carved mark: a stave with two or three arms."""
        out = [line((cx, cy - size), (cx, cy + size), size * 0.16)]
        for _ in range(rng.randint(2, 3)):
            y = cy + rng.uniform(-0.8, 0.8) * size
            side = rng.choice((-1, 1))
            out.append(line((cx, y), (cx + side * size * 0.6, y + rng.uniform(-0.5, 0.6) * size), size * 0.13))
        return out

    # Rings carved in the floor, turning against each other
    for i, (r0, r1, material, speed) in enumerate(((2.9, 3.02, "stg_cyan_deep", 0.10), (5.6, 5.72, "stg_cyan", -0.04),
                                                   (8.9, 9.2, "stg_cyan_deep", 0.025))):
        polys = hoop(0, 0, r0, r1, 40)
        marks = 8 + i * 5
        for k in range(marks):
            a = math.tau * k / marks
            polys += [line((math.cos(a) * r1, math.sin(a) * r1), (math.cos(a) * (r1 + 0.45), math.sin(a) * (r1 + 0.45)), 0.11)]
            polys.append(diamond(math.cos(a + math.pi / marks) * (r0 - 0.35), math.sin(a + math.pi / marks) * (r0 - 0.35), 0.24, 0.24))
        s.decal("ring%d" % i, [(material, polys)], y=0.012 + i * 0.002, motion="spin", speed=speed)

    # The circle of stones
    shapes = []
    for k, (w, h) in enumerate(((1.5, 3.6), (1.2, 4.6), (1.8, 3.0))):
        body = torn([(-w / 2, 0), (w / 2, 0), (w * 0.42, h * 0.62), (w * 0.3, h), (-w * 0.12, h * 1.06),
                     (-w * 0.4, h * 0.88), (-w * 0.46, h * 0.4)], 0.06, rng, 0.4)
        marks = [p for j in range(3) for p in rune(rng.uniform(-0.06, 0.06), h * (0.28 + 0.22 * j), 0.24)]
        shapes.append(s.mesh("stone%d" % k, card(body, "stg_stone") + [("stg_cyan", marks, 0.06)]))
    for i, degrees in enumerate((28, 55, 84, 112, 140, 196, 224, 252, 282, 312, 336)):
        s.add(shapes[i % 3], spot(degrees, 13.2 + rng.uniform(-0.4, 0.8)))

    # The great ward stone behind the boss, waking
    first = len(s.pieces)
    body = torn([(-3.6, 0), (3.6, 0), (3.0, 3.0), (3.3, 5.4), (1.9, 7.8), (0.4, 8.6), (-0.3, 7.6), (-1.4, 8.2),
                 (-2.9, 6.0), (-2.6, 3.6)], 0.1, rng, 0.45)
    cracks = [line((-0.3, 7.6), (0.2, 6.3), 0.14, 0.08), line((0.2, 6.3), (-0.15, 5.6), 0.08, 0.04),
              line((3.0, 3.0), (1.7, 2.4), 0.12, 0.07), line((1.7, 2.4), (1.35, 1.3), 0.07, 0.03),
              line((-2.6, 3.6), (-1.5, 3.1), 0.12, 0.04)]
    marks = [p for x, y in ((-2.0, 1.3), (-1.0, 1.1), (0, 1.0), (1.0, 1.1), (2.0, 1.3)) for p in rune(x, y, 0.34)]
    marks += [p for x, y in ((-2.1, 5.2), (2.2, 5.0)) for p in rune(x, y, 0.3)]
    s.add(s.mesh("great", card(body, "stg_stone", 0.14) + [("stg_ink", cracks, 0.06), ("stg_cyan", marks, 0.07)]),
          (0, 0, -15.0), yaw=0.0, delay=0.0)

    def almond(w, h):
        top = [(-w + 2 * w * i / 10, h * math.sin(math.pi * i / 10) ** 0.8) for i in range(11)]
        return top + [(x, -y) for x, y in reversed(top[1:-1])]
    s.add(s.mesh("eye", [("stg_cyan", [grown(almond(2.0, 0.95), 0.16)], 0.0), ("stg_ink", [almond(2.0, 0.95)], 0.02),
                         ("stg_cyan", [ngon(0, 0, 0.74, 0.74, 20)], 0.04), ("stg_ink", [diamond(0, 0, 0.3, 1.35)], 0.06),
                         ("stg_white", [ngon(0.28, 0.26, 0.11, 0.11, 8)], 0.08)]),
          (0, 4.0, -14.82), yaw=0.0, motion="eye", delay=0.75)

    # Fragments torn off the stone, circling it
    for i in range(9):
        r = rng.uniform(0.22, 0.6)
        shard = torn([(math.cos(a) * r * rng.uniform(0.6, 1.3), math.sin(a) * r * rng.uniform(0.6, 1.3))
                      for a in (math.tau * k / 6 for k in range(6))], 0.03, rng, 0.3)
        x = rng.uniform(3.6, 6.6) * (1 if i % 2 else -1)
        s.add(s.mesh("shard%d" % i, card(shard, "stg_stone", 0.06)), (x, rng.uniform(2.2, 7.5), -14.2 + rng.uniform(-1, 1)),
              yaw=0.0, motion="float", amp=rng.uniform(0.15, 0.4), speed=rng.uniform(0.6, 1.3))

    s.aside(first)

    high = torn([(-0.7, -0.3), (0.1, -0.8), (0.8, -0.1), (0.4, 0.7), (-0.5, 0.5)], 0.05, rng, 0.3)
    mark = [p for p in rune(0, 0, 0.34)]
    flying = s.mesh("high", card(high, "stg_stone", 0.08) + [("stg_cyan", mark, 0.06)])
    for degrees in (235, 258, 281, 304, 327, 40, 70, 180):
        s.add(flying, spot(degrees, rng.uniform(12.5, 15.0), rng.uniform(5.8, 9.0)), motion="float", delay=0.55,
              amp=rng.uniform(0.2, 0.5), speed=rng.uniform(0.5, 1.0))

    # A broken gate to the west, its lintel still hanging
    arch = [torn([(-3.6, 0), (-2.4, 0), (-2.5, 4.6), (-3.5, 4.4)], 0.07, rng),
            torn([(2.4, 0), (3.6, 0), (3.5, 3.0), (3.0, 3.5), (2.5, 2.9)], 0.07, rng),
            torn([(-3.9, 4.5), (-2.0, 4.8), (0.4, 5.5), (0.2, 6.1), (-2.2, 5.7), (-4.0, 5.4)], 0.07, rng)]
    layers = [("stg_rim", [grown(p, 0.1) for p in arch], 0.0), ("stg_stone", arch, 0.03),
              ("stg_cyan", [p for x, y in ((-3.0, 2.6), (-3.0, 1.4), (3.0, 1.8), (-1.2, 5.3)) for p in rune(x, y, 0.3)], 0.06)]
    s.add(s.mesh("arch", layers), spot(270, 14.6))

    crag = torn([(-5, 0), (5, 0), (4.2, 2.6), (2.9, 2.2), (2.0, 5.6), (0.9, 3.8), (-0.4, 7.4), (-1.6, 3.6),
                 (-2.6, 4.6), (-3.8, 2.0)], 0.16, rng)
    hills = s.mesh("crag", card(crag, "stg_ink", 0.12))
    for degrees in range(10, 360, 40):
        s.add(hills, spot(degrees, 21 + rng.uniform(-1, 1.5)))
    s.walls("stg_ward_wall", 17.5, 30, (1.0, 2.8), cap="stg_stone", skip=(4, 11, 26))

    s.light((-5.4, 4.2, -10.8), (0.30, 0.85, 1.0), 7.5, 15.0)
    s.light((-8.5, 3.0, -2.0), (0.25, 0.70, 0.95), 4.5, 13.0)
    s.light((6.0, 3.5, 4.0), (1.0, 0.62, 0.35), 2.6, 13.0)
    s.floor = "stg_ward_floor"
    return s


# ---------------------------------------------------------------- Ysolde: her tower of experiments
def ysolde():
    """The wizard's study: walls of books, an astrolabe in the floor, a great alembic, hanging stars and lamps."""
    s = Stage("ysolde")
    rng = s.rng

    # The astrolabe: rings, two triangles and the hours
    def triangle_lines(r, turn):
        p = [(math.cos(turn + k * math.tau / 3) * r, math.sin(turn + k * math.tau / 3) * r) for k in range(3)]
        return [line(p[k], p[(k + 1) % 3], 0.09) for k in range(3)]
    s.decal("seal", [("stg_violet", triangle_lines(5.0, math.pi / 2) + triangle_lines(5.0, -math.pi / 2)
                      + hoop(0, 0, 5.0, 5.12, 40))], y=0.012, motion="spin", speed=0.05)
    ticks = hoop(0, 0, 7.6, 7.72, 44) + hoop(0, 0, 8.6, 8.66, 44)
    for k in range(24):
        a = math.tau * k / 24
        ticks.append(line((math.cos(a) * 7.72, math.sin(a) * 7.72), (math.cos(a) * 8.6, math.sin(a) * 8.6), 0.16 if k % 6 == 0 else 0.05))
    s.decal("hours", [("stg_amber", ticks)], y=0.014, motion="spin", speed=-0.03)
    moons = hoop(0, 0, 10.3, 10.36, 48)
    stars = [star(math.cos(a) * 10.33, math.sin(a) * 10.33, 0.55, 0.15, 4, a) for a in (math.tau * k / 7 for k in range(7))]
    s.decal("orbit", [("stg_violet_deep", moons), ("stg_violet", stars)], y=0.016, motion="spin", speed=0.02)

    # Shelves all round, and tall windows with the night in them
    s.walls("stg_ysolde_wall", 17.0, 24, (4.6, 6.8), cap="stg_violet_deep")
    window = [(-0.8, 0), (0.8, 0), (0.8, 2.4), (0.55, 3.0), (0, 3.4), (-0.55, 3.0), (-0.8, 2.4)]
    bars = [line((0, 0), (0, 3.4), 0.1), line((-0.8, 1.2), (0.8, 1.2), 0.1), line((-0.8, 2.3), (0.8, 2.3), 0.1)]
    pane = s.mesh("window", [("stg_iron", [grown(window, 0.22)], 0.0), ("stg_violet", [window], 0.03), ("stg_ink", bars, 0.06)])
    for degrees in (45, 135, 225, 315):
        s.add(pane, spot(degrees, 16.3, 1.4), motion="drop")

    # The great alembic on its furnace
    first = len(s.pieces)
    belly = ngon(0, 3.2, 2.5, 2.4, 26)
    neck = torn([(-0.55, 5.3), (0.55, 5.3), (0.42, 7.2), (0.85, 7.5), (-0.85, 7.5), (-0.42, 7.2)], 0.02, rng)
    swan = [line((0.4, 7.4), (2.2, 7.9), 0.34), line((2.2, 7.9), (3.6, 6.6), 0.34, 0.26), line((3.6, 6.6), (3.9, 3.4), 0.26, 0.18)]
    brew = [(2.25 * math.cos(a), 3.2 + 2.15 * math.sin(a)) for a in (math.pi + math.pi * k / 14 for k in range(15))]
    brew += [(1.4, 3.45), (0.5, 3.1), (-0.6, 3.5), (-1.5, 3.15)]
    bubbles = [ngon(x, y, r, r, 9) for x, y, r in ((-0.9, 2.4, 0.22), (0.3, 1.9, 0.15), (1.1, 2.6, 0.28), (-0.2, 4.0, 0.13),
                                                  (0.1, 4.6, 0.09), (-0.1, 6.2, 0.11))]
    stand = [line((-2.4, 0), (-1.2, 1.5), 0.3), line((2.4, 0), (1.2, 1.5), 0.3), line((-1.9, 0.75), (1.9, 0.75), 0.24)]
    s.add(s.mesh("alembic", [("stg_bone", [grown(belly, 0.16), grown(neck, 0.12)] + swan, 0.0),
                             ("stg_violet_deep", [belly, neck], 0.03), ("stg_violet", [brew] + bubbles, 0.06),
                             ("stg_iron", stand, 0.09)]), (0, 0, -14.6), yaw=0.0, delay=0.05)
    s.add(flames(s, "furnace", "stg_white", "stg_amber", "stg_violet")[0], (0, 0, -14.3), yaw=0.0, motion="flicker", delay=0.6)
    # Rings of the orrery about it, turning
    for i, (r, speed) in enumerate(((3.5, 0.22), (4.4, -0.14))):
        polys = hoop(0, 0, r, r + 0.13, 44, start=0.25 + i, sweep=math.tau * 0.82)
        worlds = [ngon(math.cos(a) * (r + 0.06), math.sin(a) * (r + 0.06), 0.3 - 0.06 * i, 0.3 - 0.06 * i, 12)
                  for a in (0.6 + i * 1.7, 3.4 + i)]
        s.add(s.mesh("orrery%d" % i, [("stg_amber", polys, 0.0), ("stg_bone", worlds, 0.02)]),
              (0, 3.4, -14.9 - i * 0.1), yaw=0.0, motion="turn", delay=0.5 + i * 0.1, speed=speed)

    s.aside(first)

    # West: a lectern under an open book as tall as a door
    pages = [torn([(-3.0, 0.2), (0, -0.2), (0, 3.2), (-2.9, 3.7)], 0.03, rng), torn([(0, -0.2), (3.0, 0.2), (2.9, 3.7), (0, 3.2)], 0.03, rng)]
    writing = [line((side * 0.35, 0.6 + 0.34 * k), (side * (2.5 - rng.uniform(0, 0.6)), 0.82 + 0.36 * k), 0.07)
               for side in (-1, 1) for k in range(7)]
    s.add(s.mesh("book", [("stg_violet_deep", [grown(p, 0.3) for p in pages], 0.0), ("stg_bone", pages, 0.03),
                          ("stg_ink", writing, 0.06), ("stg_violet", [star(1.4, 1.8, 0.7, 0.2, 6)], 0.09)]),
          spot(270, 14.2, 1.6), motion="float", delay=0.3, amp=0.2, speed=0.7)

    # Candle stands round the floor
    stem = [line((0, 0), (0, 2.0), 0.14), line((-0.55, 1.6), (0.55, 1.6), 0.09), line((-0.55, 1.6), (-0.55, 2.0), 0.08),
            line((0.55, 1.6), (0.55, 2.0), 0.08), line((-0.5, 0), (0, 0.45), 0.1), line((0.5, 0), (0, 0.45), 0.1)]
    wax = [line((x, y), (x, y + 0.34), 0.16) for x, y in ((-0.55, 2.0), (0, 2.0), (0.55, 2.0))]
    stand = s.mesh("candles", [("stg_iron", stem, 0.0), ("stg_bone", wax, 0.03)])
    flame = [s.mesh("wick%d" % i, [("stg_amber", [[(-0.1, 0), (0, -0.07), (0.1, 0), (0.02, 0.34)]], 0.0),
                                   ("stg_white", [[(-0.045, 0.01), (0.045, 0.01), (0.008, 0.16)]], 0.02)]) for i in range(1)][0]
    for degrees in (40, 75, 118, 232, 298, 325):
        x, _, z = spot(degrees, 12.3)
        yaw = math.atan2(-x, -z)
        s.add(stand, (x, 0, z))
        for dx in (-0.55, 0.0, 0.55):
            s.add(flame, (x + math.cos(yaw) * dx, 2.34, z - math.sin(yaw) * dx), yaw=yaw, motion="flicker", delay=0.8)

    # Stacks of books
    for degrees in (20, 60, 100, 160, 205, 248, 340):
        layers, y = [[], [], []], 0.0
        for k in range(rng.randint(4, 8)):
            w, h, dx = rng.uniform(0.7, 1.3), rng.uniform(0.16, 0.3), rng.uniform(-0.18, 0.18)
            book = [(dx - w / 2, y), (dx + w / 2, y), (dx + w / 2, y + h), (dx - w / 2, y + h)]
            layers[k % 3].append(book)
            y += h + 0.03
        s.add(s.mesh("stack%d" % degrees, [(m, p, 0.02 * i) for i, (m, p) in
                     enumerate(zip(("stg_violet_deep", "stg_bone", "stg_iron"), layers)) if p]), spot(degrees, 13.4 + rng.uniform(-0.3, 0.8)))

    # Paper stars, a moon and lamps on their threads
    def thread(length):
        return ("stg_iron", [line((0, 0), (0, length), 0.035)], 0.0)
    crescent = [(math.cos(a) * 1.1, math.sin(a) * 1.1) for a in (math.radians(60 + 240 * k / 16) for k in range(17))]
    crescent += [(0.42 + math.cos(a) * 0.82, math.sin(a) * 0.85) for a in (math.radians(268 - 176 * k / 12) for k in range(13))]
    s.add(s.mesh("moon", [thread(6.0), ("stg_rim", [grown(crescent, 0.1)], 0.01), ("stg_bone", [crescent], 0.03)]),
          (-5.6, 6.4, -12.6), yaw=0.0, motion="swing", delay=0.45, amp=0.07, speed=0.8)
    big = s.mesh("star", [thread(6.0), ("stg_amber", [star(0, 0, 0.62, 0.17, 4)], 0.03)])
    small = s.mesh("spark", [thread(6.0), ("stg_violet", [star(0, 0, 0.4, 0.11, 4)], 0.03)])
    for i, (x, y, z) in enumerate(((5.2, 7.0, -13), (7.8, 5.6, -10.5), (-9.5, 6.6, -9), (-12.6, 5.4, -3), (-12.4, 6.8, 4),
                                    (-8, 6.0, 11), (3, 6.4, 13), (11.5, 6.2, 6), (12.5, 5.6, -4), (-2.8, 8.4, -13.6))):
        s.add(big if i % 2 else small, (x, y, z), motion="swing", delay=0.3 + 0.04 * i, amp=rng.uniform(0.05, 0.1),
              speed=rng.uniform(0.7, 1.3))
    cage = [(-0.34, -0.5), (0.34, -0.5), (0.44, 0.2), (0, 0.55), (-0.44, 0.2)]
    lamp = s.mesh("lamp", [thread(6.0), ("stg_iron", [grown(cage, 0.12)], 0.01), ("stg_amber", [cage], 0.03),
                           ("stg_iron", [line((0, -0.5), (0, 0.5), 0.06), line((-0.4, 0), (0.4, 0), 0.06)], 0.05)])
    for degrees in (322, 38, 250, 112):
        s.add(lamp, spot(degrees, 11.8, 4.6), motion="swing", delay=0.55, amp=0.05, speed=0.9)

    s.light((-5.4, 4.0, -10.6), (0.68, 0.36, 1.0), 7.5, 15.0)
    s.light((-9.0, 4.2, -1.0), (1.0, 0.62, 0.28), 4.0, 13.0)
    s.light((6.0, 3.6, 4.0), (0.62, 0.40, 1.0), 3.0, 13.0)
    s.floor = "stg_ysolde_floor"
    return s


# ---------------------------------------------------------------- Tamsin: the burnt training yard
def tamsin():
    """Where the two of them learned to hunt, now ash: the duelling circle, drill posts, the fallen bell shrine."""
    s = Stage("tamsin")
    rng = s.rng

    # The duelling circle, chalked in gold and half scuffed away
    ring = []
    for start, sweep in ((0.2, 1.7), (2.2, 1.2), (3.7, 2.2)):
        ring += hoop(0, 0, 4.6, 4.76, 18, start=start, sweep=sweep)
    for side in (-1, 1):
        ring.append(line((side * 1.0, -2.6), (side * 1.0, -1.2), 0.1))
        ring.append(line((side * 1.0, 1.2), (side * 1.0, 2.6), 0.1))
    ring += [line((-0.55, -0.55), (0.55, 0.55), 0.1), line((-0.55, 0.55), (0.55, -0.55), 0.1)]
    s.decal("circle", [("stg_gold", ring)], y=0.012)
    scorch = [torn(ngon(x, y, rx, ry, 9, rng.uniform(0, 3)), 0.22, rng, 0.3)
              for x, y, rx, ry in ((-6, 4, 2.0, 1.2), (5, 7, 1.6, 2.1), (-4, -7.5, 2.4, 1.5), (7.5, -5, 1.4, 1.0), (-9, -2, 1.3, 2.0))]
    s.decal("scorch", [("stg_ink", scorch)], y=0.008)
    s.decal("outer", [("stg_ash", hoop(0, 0, 9.4, 9.65, 36, start=0.6, sweep=2.4) + hoop(0, 0, 9.4, 9.65, 30, start=3.6, sweep=2.1))], y=0.01)

    # The bell shrine behind Tamsin
    first = len(s.pieces)
    posts = [torn([(-4.3, 0), (-3.1, 0), (-3.25, 7.2), (-4.1, 7.0)], 0.06, rng), torn([(3.1, 0), (4.3, 0), (4.15, 6.0), (3.7, 6.7), (3.25, 5.8)], 0.06, rng)]
    beam = [torn([(-4.9, 6.9), (-0.5, 7.35), (1.6, 7.1), (1.3, 7.9), (-0.8, 8.2), (-5.0, 7.7)], 0.07, rng),
            torn([(2.4, 6.3), (5.0, 5.7), (5.15, 6.45), (2.7, 7.2)], 0.07, rng)]
    roof = [torn([(-5.6, 7.7), (-2.0, 9.4), (-1.4, 10.3), (-0.7, 9.2), (0.9, 8.1), (-2.4, 8.25)], 0.1, rng)]
    wood = posts + beam
    s.add(s.mesh("shrine", [("stg_rim", [grown(p, 0.12) for p in wood + roof], 0.0), ("stg_ash", wood, 0.03), ("stg_ink", roof, 0.05)]),
          (0, 0, -14.8), yaw=0.0, delay=0.05)
    dome = [(-1.7, -3.0), (-1.45, -2.6), (-1.15, -1.0), (-0.85, -0.3), (-0.3, 0), (0.3, 0), (0.85, -0.3), (1.15, -1.0),
            (1.45, -2.6), (1.7, -3.0)]
    bands = [line((-1.32, -2.2), (1.32, -2.2), 0.14), line((-1.02, -0.8), (1.02, -0.8), 0.1)]
    crack = [line((0.5, -3.0), (0.2, -2.2), 0.12, 0.07), line((0.2, -2.2), (0.45, -1.5), 0.07, 0.02)]
    s.add(s.mesh("bell", [("stg_iron", [line((0, 0), (0, 0.9), 0.16), ngon(0, -3.15, 0.26, 0.26, 10)], 0.0),
                          ("stg_rim", [grown(dome, 0.1)], 0.01), ("stg_gold", [dome], 0.03), ("stg_ink", bands + crack, 0.06)]),
          (-0.4, 6.45, -14.5), yaw=0.0, motion="swing", delay=0.5, amp=0.12, speed=1.1, pivot=0.9)

    s.aside(first)

    # Pennants from the old drills, strung high and scorched
    for degrees in (248, 283, 315, 40):
        rope = [line((-3.2, 0.3), (0, -0.2), 0.05), line((0, -0.2), (3.2, 0.3), 0.05)]
        flags = [[(x - 0.36, y), (x + 0.36, y), (x + rng.uniform(-0.2, 0.2), y - rng.uniform(0.8, 1.5))]
                 for x, y in ((-2.4, 0.17), (-1.2, -0.02), (0, -0.2), (1.2, -0.02), (2.4, 0.17))]
        s.add(s.mesh("pennants%d" % degrees, [("stg_iron", rope, 0.0), ("stg_gold", flags[::2], 0.02),
                                              ("stg_ash", flags[1::2], 0.02)]),
              spot(degrees, 13.6, rng.uniform(6.2, 7.6)), motion="drop", delay=0.5)

    # Drill posts: sacking and crossed arms, some broken
    def post(name, broken):
        h = 1.7 if broken else 2.4
        wood = [torn([(-0.17, 0), (0.17, 0), (0.14, h), (0.02, h + (0.25 if broken else 0.06)), (-0.13, h - 0.05)], 0.02, rng)]
        arms = [] if broken else [line((-0.8, 1.6), (0.8, 1.75), 0.17)]
        sack = [torn(ngon(0, 1.15, 0.38, 0.5, 10), 0.05, rng, 0.2)]
        rope = [line((-0.36, 1.0), (0.36, 1.12), 0.07), line((-0.34, 1.34), (0.34, 1.22), 0.07)]
        cuts = [line((-0.2, 1.45), (0.22, 0.95), 0.04), line((-0.05, 1.55), (0.3, 1.2), 0.04)]
        return s.mesh(name, [("stg_rim", [grown(p, 0.06) for p in wood + sack], 0.0), ("stg_ash", wood + arms, 0.03),
                             ("stg_bone", sack, 0.05), ("stg_ink", rope + cuts, 0.07)])
    whole, broken = post("post", False), post("stump", True)
    for i, degrees in enumerate((32, 52, 71, 119, 141, 207, 231, 297, 322)):
        s.add(broken if i % 3 == 2 else whole, spot(degrees, 12.2 + rng.uniform(-0.3, 1.0)))

    # West: two crossed rapiers on a great banner
    cloth = torn([(-2.4, 1.0), (-1.0, 1.8), (0, 0.9), (1.1, 1.7), (2.4, 1.1), (2.5, 6.6), (-2.5, 6.6)], 0.1, rng, 0.3)

    def rapier(side):
        a, b = (side * -1.7, 2.2), (side * 1.6, 5.8)
        dx, dy = (b[0] - a[0]) / 4.9, (b[1] - a[1]) / 4.9
        grip = (a[0] + dx * 0.9, a[1] + dy * 0.9)
        return [line(grip, b, 0.17, 0.02), line(a, grip, 0.14), line((grip[0] - dy * 0.55, grip[1] + dx * 0.55),
                (grip[0] + dy * 0.55, grip[1] - dx * 0.55), 0.14), ngon(a[0], a[1], 0.16, 0.16, 8)]
    s.add(s.mesh("colours", [("stg_rim", [grown(cloth, 0.12)], 0.0), ("stg_ash", [cloth], 0.03),
                             ("stg_gold", rapier(1) + rapier(-1), 0.06), ("stg_ink", hoop(0, 4.0, 1.05, 1.22, 24), 0.09),
                             ("stg_iron", [line((-2.9, 6.6), (2.9, 6.6), 0.22), line((-2.8, 0), (-2.8, 6.8), 0.2), line((2.8, 0), (2.8, 6.8), 0.2)], 0.1)]),
          spot(270, 14.4))

    # Braziers
    bowl = [(-0.8, 1.35), (0.8, 1.35), (0.55, 0.95), (0.18, 0.8), (-0.18, 0.8), (-0.55, 0.95)]
    legs = [line((-0.6, 0), (-0.15, 0.85), 0.12), line((0.6, 0), (0.15, 0.85), 0.12), line((0, 0), (0, 0.85), 0.1)]
    brazier = s.mesh("brazier", [("stg_rim", [grown(bowl, 0.06)], 0.08), ("stg_iron", [bowl] + legs, 0.11)])
    fire = flames(s, "fire", "stg_white", "stg_amber", "stg_ember")
    for degrees, radius in ((338, 12.6), (18, 12.8), (96, 12.8), (255, 12.4), (290, 13.0), (158, 12.8)):
        x, _, z = spot(degrees, radius)
        yaw = math.atan2(-x, -z)
        s.add(brazier, (x, 0, z))
        for i, part in enumerate(fire):
            s.add(part, (x, 1.3, z), yaw=yaw, motion="flicker", delay=0.55 + 0.06 * i)

    # What is left of the great hall, with fire still behind its windows
    shell = torn([(-5.5, 0), (5.5, 0), (5.3, 3.6), (4.2, 3.2), (3.8, 5.4), (2.6, 4.9), (1.8, 6.8), (1.0, 5.2),
                  (-0.6, 5.8), (-1.4, 4.0), (-3.0, 4.6), (-3.4, 6.2), (-4.2, 4.2), (-5.4, 4.6)], 0.14, rng)
    holes = [[(x - 0.4, 1.2), (x + 0.4, 1.2), (x + 0.4, 2.4), (x, 2.9), (x - 0.4, 2.4)] for x in (-3.4, -1.3, 1.5, 3.6)]
    hall = s.mesh("hall", card(shell, "stg_ink", 0.13) + [("stg_ember", holes, 0.06),
                  ("stg_ink", [p for x in (-3.4, -1.3, 1.5, 3.6) for p in (line((x, 1.2), (x, 2.9), 0.09), line((x - 0.4, 2.0), (x + 0.4, 2.0), 0.09))], 0.09)])
    for degrees in (322, 36, 250, 120, 180):
        s.add(hall, spot(degrees, 20.5))
    dead = s.mesh("tree", [("stg_ink", tree(random.Random(5)), 0.0)])
    for degrees in (300, 345, 15, 62, 92, 212, 275):
        s.add(dead, spot(degrees, 18.6 + rng.uniform(-0.6, 0.6)))
    s.walls("stg_tamsin_wall", 17.2, 28, (0.8, 2.6), cap="stg_ash", skip=(3, 9, 17, 23))

    s.light((-5.4, 4.0, -10.6), (1.0, 0.72, 0.28), 7.0, 15.0)
    s.light((-10.0, 2.6, -2.0), (1.0, 0.42, 0.12), 5.0, 12.0)
    s.light((8.0, 2.6, 6.0), (1.0, 0.50, 0.18), 3.6, 12.0)
    s.floor = "stg_tamsin_floor"
    return s


# ---------------------------------------------------------------- Balthazar: the Diamond's vault
def balthazar():
    """The hypnotist's hall: the Diamond over everything, eyes that open, a spiral of a floor and the sleepers."""
    s = Stage("balthazar")
    rng = s.rng

    # Squares within squares, each turning its own way: hard not to follow them in
    def frame(r, w):
        outer, inner = [(r, 0), (0, r), (-r, 0), (0, -r)], [(r - w, 0), (0, r - w), (w - r, 0), (0, w - r)]
        return [[outer[i], outer[(i + 1) % 4], inner[(i + 1) % 4], inner[i]] for i in range(4)]
    for i, r in enumerate((2.2, 3.7, 5.3, 7.1, 9.0, 11.2)):
        s.decal("frame%d" % i, [("stg_crimson" if i % 2 == 0 else "stg_wine", frame(r, 0.16 + 0.04 * i))],
                y=0.01 + 0.002 * i, motion="spin", delay=0.05 * i, speed=(0.16 - 0.018 * i) * (1 if i % 2 else -1))

    # The Diamond
    first = len(s.pieces)
    crown, table = [(-2.3, 1.0), (-1.35, 2.0), (1.35, 2.0), (2.3, 1.0)], [(-1.35, 2.0), (-0.55, 1.0), (0.55, 1.0), (1.35, 2.0)]
    gem = [(0, -2.8), (2.3, 1.0), (1.35, 2.0), (-1.35, 2.0), (-2.3, 1.0)]
    dark = [[(0, -2.8), (-2.3, 1.0), (-0.9, 1.0)], [(0, -2.8), (0.9, 1.0), (0.35, 1.0)], [(-2.3, 1.0), (-1.35, 2.0), (-0.55, 1.0)]]
    bright = [[(0, -2.8), (-0.35, 1.0), (0.35, 1.0)], table]
    s.add(s.mesh("diamond", [("stg_white", [grown(gem, 0.14)], 0.0), ("stg_pale", [gem], 0.03), ("stg_cyan", dark, 0.06),
                             ("stg_white", bright, 0.09), ("stg_crimson", [ngon(0, 0.15, 0.3, 0.52, 10)], 0.12),
                             ("stg_ink", [diamond(0, 0.15, 0.13, 0.66)], 0.14)]),
          (0, 4.1, -14.2), yaw=0.0, motion="float", delay=0.35, amp=0.25, speed=0.8)
    rays = [[(0, 0), (math.cos(a - w) * r, math.sin(a - w) * r), (math.cos(a + w) * r, math.sin(a + w) * r)]
            for a, w, r in ((math.tau * k / 16, 0.05 if k % 2 else 0.085, 5.2 if k % 2 else 7.2) for k in range(16))]
    s.add(s.mesh("rays", [("stg_wine", rays, 0.0)]), (0, 4.1, -15.0), yaw=0.0, motion="turn", delay=0.2, speed=0.07)
    for i, r in enumerate((3.6, 4.5)):
        s.add(s.mesh("halo%d" % i, [("stg_crimson", hoop(0, 0, r, r + 0.09, 40), 0.0),
                                    ("stg_bone", [diamond(math.cos(a) * r, math.sin(a) * r, 0.34, 0.6)
                                                  for a in (math.tau * k / (6 + 2 * i) for k in range(6 + 2 * i))], 0.02)]),
              (0, 4.1, -14.8 + 0.1 * i), yaw=0.0, motion="turn", delay=0.4, speed=0.18 * (1 if i else -1))

    def chain(length):
        links = []
        for k in range(int(length / 0.34)):
            y = k * 0.34
            if k % 2:
                links.append(line((0, y - 0.04), (0, y + 0.38), 0.07))
            else:
                links += hoop(0, y + 0.17, 0.11, 0.2, 10, squash=1.35)
        return links
    hang = s.mesh("chain", [("stg_iron", chain(9.0), 0.0)])
    for x in (-5.6, -3.4, 3.4, 5.6):
        s.add(hang, (x, 4.6 + rng.uniform(-0.6, 0.6), -14.4), yaw=0.0, motion="swing", delay=0.3, amp=0.025, speed=0.7, pivot=9.0)

    s.aside(first)

    # His eyes, opening in the dark
    def eye(name, w, h):
        top = [(-w + 2 * w * i / 10, h * math.sin(math.pi * i / 10) ** 0.8) for i in range(11)]
        lid = top + [(x, -y) for x, y in reversed(top[1:-1])]
        lashes = [line((x, y * 1.15), (x * 1.3, y * 1.15 + h * 0.7), 0.09, 0.02) for x, y in top[2:-2:2]]
        return s.mesh(name, [("stg_crimson", [grown(lid, 0.12)] + lashes, 0.0), ("stg_bone", [lid], 0.02),
                             ("stg_crimson", [ngon(0, 0, h * 0.82, h * 0.82, 16)], 0.04),
                             ("stg_ink", [ngon(0, 0, h * 0.14, h * 0.7, 10)], 0.06)])
    great, small = eye("eye", 1.5, 0.7), eye("peep", 0.85, 0.4)
    for i, (degrees, y, big) in enumerate(((322, 5.4, True), (38, 5.6, True), (270, 4.8, True), (292, 7.4, False),
                                           (248, 6.6, False), (68, 4.6, False), (112, 5.0, False), (180, 5.4, True),
                                           (260, 9.2, False), (306, 8.8, True))):
        s.add(great if big else small, spot(degrees, 15.4, y), motion="eye", delay=0.6 + 0.04 * i)

    # The sleepers who believe they are his: hooded, standing, eyes shut
    def sleeper(name, lean):
        body = torn([(-0.75, 0), (0.75, 0), (0.55, 1.4), (0.62, 1.75), (0.36, 2.0), (0.3 + lean, 2.42), (lean, 2.62),
                     (-0.3 + lean, 2.42), (-0.36, 2.0), (-0.62, 1.75), (-0.55, 1.4)], 0.025, rng, 0.25)
        face = ngon(lean * 0.8, 2.18, 0.2, 0.25, 10)
        shut = [line((lean * 0.8 - 0.14, 2.22), (lean * 0.8 - 0.03, 2.18), 0.035), line((lean * 0.8 + 0.03, 2.18), (lean * 0.8 + 0.14, 2.22), 0.035)]
        clasp = [diamond(lean * 0.4, 1.55, 0.17, 0.27)]
        return s.mesh(name, [("stg_wine", [grown(body, 0.09)], 0.0), ("stg_ink", [body], 0.03), ("stg_bone", [face], 0.05),
                             ("stg_ink", shut, 0.07), ("stg_crimson", clasp, 0.07)])
    a, b = sleeper("sleeper", 0.12), sleeper("nodder", -0.16)
    for i, degrees in enumerate((24, 42, 58, 76, 100, 124, 144, 164, 196, 216, 236, 284, 302, 318, 336)):
        s.add(a if i % 2 else b, spot(degrees, 12.6 + rng.uniform(-0.25, 0.6)), motion="sway", delay=0.2 + 0.02 * i,
              amp=rng.uniform(0.025, 0.05), speed=rng.uniform(0.5, 0.8))

    # Crimson drapes hung between the crystal
    cloth = torn([(-0.95, 0.7), (0, 0), (0.95, 0.7), (1.05, 5.6), (-1.05, 5.6)], 0.04, rng, 0.25)
    drape = s.mesh("drape", [("stg_rim", [grown(cloth, 0.08)], 0.0), ("stg_wine", [cloth], 0.03),
                             ("stg_crimson", [diamond(0, 3.5, 0.9, 1.5), line((0, 0.5), (0, 2.6), 0.12)], 0.06),
                             ("stg_iron", [line((-1.4, 5.6), (1.4, 5.6), 0.18)], 0.08)])
    for degrees in (50, 90, 130, 230, 260, 310, 346, 14):
        s.add(drape, spot(degrees, 16.3, 0.4), motion="drop")
    spike = torn([(-2.0, 0), (2.0, 0), (1.0, 4.0), (1.5, 4.4), (0.2, 9.0), (-0.4, 6.0), (-1.4, 6.8), (-1.2, 3.2)], 0.05, rng)
    spikes = s.mesh("spike", [("stg_crimson", [grown(spike, 0.1)], 0.0), ("stg_ink", [spike], 0.03)])
    for degrees in range(0, 360, 36):
        s.add(spikes, spot(degrees, 20.5 + rng.uniform(-0.8, 0.8)))
    s.walls("stg_balthazar_wall", 17.4, 26, (2.0, 4.4), cap="stg_wine")

    for i in range(14):
        h = rng.uniform(0.35, 0.95)
        shard = s.mesh("splinter%d" % i, [("stg_white", [grown(diamond(0, 0, h * 0.45, h), 0.04)], 0.0),
                                          ("stg_pale" if i % 3 else "stg_crimson", [diamond(0, 0, h * 0.45, h)], 0.02)])
        degrees = rng.choice((-1, 1)) * rng.uniform(18, 160)
        s.add(shard, spot(degrees, rng.uniform(12.0, 15.0), rng.uniform(2.4, 7.5)), motion="float", delay=0.5,
              amp=rng.uniform(0.15, 0.45), speed=rng.uniform(0.5, 1.4))

    s.light((-5.2, 4.2, -10.4), (0.62, 0.85, 1.0), 6.5, 15.0)
    s.light((-9.0, 3.2, -2.0), (1.0, 0.10, 0.16), 6.0, 14.0)
    s.light((7.0, 3.2, 5.0), (1.0, 0.16, 0.22), 3.6, 13.0)
    s.floor = "stg_balthazar_floor"
    return s


# Chapter number -> its boss (data.lua) and stage
STAGES = {1: ("waking_ward", waking_ward), 2: ("ysolde", ysolde), 3: ("tamsin", tamsin), 4: ("balthazar", balthazar)}


def centre(level):
    """Well beyond the level and its scenery, inside the camera's far plane of whatever looks back."""
    half_x = max(abs(x) + hx for x, _, hx, _, _ in level["walls"])
    return (round(half_x + 75.0), 0)


def layout(level):
    """What battle/stage.lua needs, for the level's Lua data."""
    boss, build = STAGES[level["chapter"]]
    s = build()
    cx, cz = centre(level)
    pieces = []
    for p in s.pieces:
        entry = {k: (round(v, 3) if isinstance(v, float) else v) for k, v in p.items() if k not in ("parts", "pos", "name")}
        entry["name"] = p["name"]
        entry["x"], entry["y"], entry["z"] = (round(v, 3) for v in p["pos"])
        pieces.append(entry)
    for b in s.boxes:
        pieces.append({"name": b["name"], "motion": "sink", "delay": b["delay"], "x": round(b["pos"][0], 3),
                       "y": round(b["pos"][1], 3), "z": round(b["pos"][2], 3), "yaw": round(b["yaw"], 3),
                       "height": round(b["pos"][1] + b["size"][1] / 2, 3)})
    return {"boss": boss, "x": cx, "z": cz, "face": "n", "side": 1, "room": 11.5,
            "lights": [{"name": n, "intensity": i} for n, _, _, i, _ in s.lights],
            "pieces": pieces}


def entities(level, ctx):
    """The BossStage entity for the level's scene. ctx: scene, actor, transform, point_light, cube, model."""
    _, build = STAGES[level["chapter"]]
    s = build()
    cx, cz = centre(level)
    children = [ctx.cube("StageFloor", (0, -0.1, 0), (44.0, 0.2, 44.0), s.floor, shadows=False)]
    for p in s.pieces:
        parts = [ctx.model("%sPart%d" % (p["name"], i + 1), "%s/%s.obj" % (FOLDER, mesh), material)
                 for i, (mesh, material) in enumerate(p["parts"])]
        children.append(ctx.scene(p["name"], {"TransformComponent": ctx.transform(p["pos"], p["yaw"])}, parts))
    for b in s.boxes:
        children.append(ctx.cube(b["name"], b["pos"], b["size"], b["material"], yaw=b["yaw"], shadows=False))
    for name, pos, rgb, intensity, reach in s.lights:
        light = ctx.point_light(name, pos, rgb, intensity, reach)
        children.append(light)
    return ctx.actor("BossStage", (cx, 0, cz), 0.0, children)


def probe_points(level):
    cx, cz = centre(level)
    return [(cx, 1.5, cz - 4.0), (cx - 6.0, 1.5, cz + 5.0), (cx + 6.0, 1.5, cz + 5.0)]


# ---------------------------------------------------------------- the fog of the entrance (battle/entrance.lua)
def veil_png(seed, width=192, height=576):
    """A bank of black fog, solid in its middle, its upper and lower edges billows with a violet rim."""
    rng = random.Random(seed)
    grid = [[rng.random() for _ in range(64)] for _ in range(64)]

    def noise(x, y):
        i, j = int(x), int(y)
        fx, fy = x - i, y - j
        fx, fy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)
        a, b = grid[j % 64][i % 64], grid[j % 64][(i + 1) % 64]
        c, d = grid[(j + 1) % 64][i % 64], grid[(j + 1) % 64][(i + 1) % 64]
        return a + (b - a) * fx + (c - a + (a - b - c + d) * fx) * fy

    rows = []
    for y in range(height):
        row = bytearray([0])
        depth = min(y, height - 1 - y) / (height * 0.1)  # 0 at either end, 1 and more where it is solid
        for x in range(width):
            # the picture is stretched half as much again across as down, so the billows are drawn narrow
            billow = noise(x / 14, y / 26) * 0.6 + noise(x / 6 + 7, y / 12) * 0.3 + noise(x / 2.5, y / 5 + 9) * 0.1
            billow = min(1.0, max(0.0, (billow - 0.5) * 1.8 + 0.5))
            alpha = min(1.0, max(0.0, (depth - billow) / 0.12 + 0.5))
            if depth <= 0.0:
                alpha = 0.0
            elif depth >= 1:
                alpha = 1.0
            alpha = alpha * alpha * (3 - 2 * alpha)
            # violet along the rim of the billows, so that the edge reads against a dark scene; black inside
            rim = max(0.0, 1 - max(0.0, depth - billow) / 0.45) ** 2
            row += bytes((int(4 + 88 * rim), int(2 + 60 * rim), int(7 + 122 * rim), int(255 * alpha)))
        rows.append(bytes(row))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b""))


VEIL_RML = """<rml>
<head>
    <title>Veil</title>
    <style>
        body { width: 100%; height: 100%; pointer-events: none; }
        img { display: block; position: absolute; width: 140%; height: 300%; left: -20%; top: 100%; }
    </style>
</head>
<body id="veil">
    <img id="v1" src="img/veil_1.png"/>
    <img id="v2" src="img/veil_2.png"/>
    <img id="v3" src="img/veil_3.png"/>
</body>
</rml>
"""


def write(write_file, chapters):
    for i in (1, 2, 3):
        write_file("game/stealth/ui/img/veil_%d.png" % i, veil_png(40 + i))
    write_file("game/stealth/ui/veil.rml", VEIL_RML)
    for chapter in chapters:
        s = STAGES[chapter][1]()
        for name, (polygons, z, flat) in s.meshes.items():
            write_file("%s/%s.obj" % (FOLDER, name), obj(polygons, z, flat))
