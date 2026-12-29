"""Writes the combat effects' textures and Effekseer projects, then exports them.

Run from anywhere: python gen_efk.py [path to Effekseer.exe]. The .efkproj files can also be opened and
tuned in the Effekseer editor (1.5x); re-running this script overwrites them.
"""
import math, os, random, struct, subprocess, sys, zlib

HERE = os.path.dirname(os.path.abspath(__file__))


# Textures: white with the shape in alpha ---------------------------------------

def png(name, size, alpha):
    rows = bytearray()
    for y in range(size):
        rows.append(0)
        for x in range(size):
            u, v = (x + 0.5) / size * 2 - 1, (y + 0.5) / size * 2 - 1
            a = int(max(0.0, min(1.0, alpha(u, v))) * 255)
            rows += bytes((255, 255, 255, a))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    with open(os.path.join(HERE, "textures", name), "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b""))


def value_noise(seed):
    r = random.Random(seed)
    grid = [[r.random() for _ in range(64)] for _ in range(64)]

    def at(x, y):
        i, j = int(math.floor(x)), int(math.floor(y))
        fx, fy = x - i, y - j
        fx, fy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)
        a = grid[i % 64][j % 64] * (1 - fx) + grid[(i + 1) % 64][j % 64] * fx
        b = grid[i % 64][(j + 1) % 64] * (1 - fx) + grid[(i + 1) % 64][(j + 1) % 64] * fx
        return a * (1 - fy) + b * fy

    return at


def textures():
    n = value_noise(7)
    png("glow.png", 128, lambda u, v: max(0, 1 - math.hypot(u, v)) ** 2.2)
    png("flare.png", 256, lambda u, v: max(
        math.exp(-abs(v) * 60) * max(0, 1 - abs(u)) ** 1.5,
        math.exp(-abs(u) * 60) * max(0, 1 - abs(v)) ** 1.5 * 0.8,
        max(0, 1 - math.hypot(u, v) * 3.5) ** 2))
    # Dry brush strokes running along u, for the body of rings and arcs
    png("brush.png", 256, lambda u, v: (0.25 + 1.2 * n(u * 3 + 9, v * 22) * n(u * 7, v * 9 + 3))
        * min(1, (1 - abs(v)) * 3))

    # Billowing smoke: warped noise, soft all round
    def smoke(u, v):
        wu, wv = n(u * 2.2 + 5, v * 2.2 + 1) - 0.5, n(u * 2.2 + 31, v * 2.2 + 17) - 0.5
        x, y = u + wu * 0.7, v + wv * 0.7
        f = n(x * 3 + 20, y * 3 + 20) * 0.55 + n(x * 7, y * 7) * 0.3 + n(x * 15, y * 15) * 0.15
        fall = max(0.0, 1 - math.hypot(u, v) ** 2)
        return fall * fall * max(0.0, f - 0.25) * 2.6

    png("smoke.png", 256, smoke)

    # A hot core with fine uneven rays, for the instant of contact
    def flash(u, v):
        r = math.hypot(u, v)
        turn = (math.atan2(v, u) / (2 * math.pi)) % 1.0
        ray = n(turn * 63.99, 3.0) ** 4 * n(turn * 23.0, 9.0) * 2.2
        return math.exp(-r * r * 22) + ray * max(0.0, 1 - r) ** 1.6

    png("flash.png", 256, flash)

    # A broken chip of stone: a ragged, lopsided polygon
    corners = [(0.0, 0.95), (0.9, 0.35), (1.9, 0.55), (2.7, 0.2), (3.6, 0.8), (4.4, 0.3), (5.3, 0.5)]

    def chip(u, v):
        angle = math.atan2(v, u) % (2 * math.pi)
        pts = corners + [(corners[0][0] + 2 * math.pi, corners[0][1])]
        for (a0, r0), (a1, r1) in zip(pts, pts[1:]):
            if a0 <= angle <= a1:
                p0 = (r0 * math.cos(a0), r0 * math.sin(a0))
                p1 = (r1 * math.cos(a1), r1 * math.sin(a1))
                d = (math.cos(angle), math.sin(angle))
                e = (p1[0] - p0[0], p1[1] - p0[1])
                edge = (p0[0] * e[1] - p0[1] * e[0]) / (d[0] * e[1] - d[1] * e[0])
                return (edge - math.hypot(u, v)) * 24
        return 0.0

    png("debris.png", 64, chip)



# Project files -----------------------------------------------------------------

def tag(name, *children):
    body = "".join(str(c) for c in children if c is not None)
    return "<%s>%s</%s>" % (name, body, name)


def rand(name, center, spread=0.0):
    return tag(name, tag("Center", center), tag("Max", center + spread), tag("Min", center - spread))


def vec(name, x=0.0, y=0.0, z=0.0, sx=0.0, sy=0.0, sz=0.0):
    return tag(name, rand("X", x, sx), rand("Y", y, sy), rand("Z", z, sz))


def rgba(name, c):
    return tag(name, *[tag(k, int(v)) for k, v in zip("RGBA", c)])


def node(name, kind, life, count=1, every=1.0, start=0, color=(255, 255, 255, 255), color_end=None,
         texture=None, additive=True, size=None, spin=None, angle=None, velocity=None, speed_spread=None,
         gravity=0.0, radius=None, fade_in=0, fade_out=0, ring=None, billboard=0, position=None, children=(),
         life_spread=0, angle_spread=0.0, ztest=True, raise_quad=False):
    """One emitter. size is (start, end) uniform scale; angle is the roll in degrees."""
    common = tag("CommonValues",
                 tag("MaxGeneration", tag("Value", count)),
                 rand("Life", life, life_spread),
                 rand("GenerationTime", every),
                 rand("GenerationTimeOffset", start))
    location = None
    if velocity is not None or gravity or position is not None:
        p = position or (0, 0, 0)
        v = velocity or (0, 0, 0)
        s = speed_spread or (0, 0, 0)
        location = tag("LocationValues", tag("Type", 1), tag("PVA", vec("Location", *p), vec("Velocity", *v, *s),
                                                             vec("Acceleration", y=-gravity)))
    rotation = None
    if angle is not None or spin is not None or angle_spread:
        rotation = tag("RotationValues", tag("Type", 1), tag("PVA",
                       vec("Rotation", z=angle or 0, sz=angle_spread), vec("Velocity", z=spin or 0)))
    scaling = None
    if size is not None:
        scaling = tag("ScalingValues", tag("Type", 4), tag("SingleEasing", rand("Start", size[0]),
                      rand("End", size[1]), tag("StartSpeed", 30), tag("EndSpeed", -30)))
    generation = None
    if radius is not None:
        generation = tag("GenerationLocationValues", tag("EffectsRotation", "True"), tag("Type", 1),
                         tag("Sphere", rand("Radius", radius), rand("RotationX", 0, 180), rand("RotationY", 0, 180)))
    # Sprites keep one colour and fade out: colour easing on a sprite exports to one which never draws
    if kind == "sprite" and color_end is not None and color_end[3] == 0 and not fade_out:
        fade_out = max(1, int(life * 0.7))
    renderer = tag("RendererCommonValues",
                   tag("ColorTexture", "textures/" + texture) if texture else None,
                   tag("AlphaBlend", 2 if additive else 1),
                   None if ztest else tag("ZTest", "False"),
                   tag("ZWrite", "False"),
                   tag("FadeInType", 1) + tag("FadeIn", tag("Frame", fade_in)) if fade_in else None,
                   tag("FadeOutType", 1) + tag("FadeOut", tag("Frame", fade_out)) if fade_out else None)
    if kind == "sprite":
        corners = None
        if raise_quad:  # pivot at the bottom edge
            corners = tag("Position", 1) + "".join(
                tag("Position_Fixed_" + k, tag("X", x), tag("Y", y))
                for k, x, y in (("LL", -0.5, 0), ("LR", 0.5, 0), ("UL", -0.5, 1), ("UR", 0.5, 1)))
        drawing = tag("DrawingValues", tag("Type", 2), tag("Sprite",
                      tag("Billboard", billboard), tag("ColorAll", 0), rgba("ColorAll_Fixed", color),
                      corners))
    elif kind == "ring":
        outer, inner, sweep, ratio = ring["outer"], ring["inner"], ring.get("sweep", 360), ring.get("mid", 0.5)

        def radius_of(label, r):
            return (tag(label, 2) + tag(label + "_Easing",
                    tag("Start", rand("X", r[0]), rand("Y", 0)), tag("End", rand("X", r[1]), rand("Y", 0)),
                    tag("StartSpeed", 30), tag("EndSpeed", -30)))

        clear = color[:3] + (0,)
        drawing = tag("DrawingValues", tag("Type", 4), tag("Ring",
                      tag("Billboard", billboard), tag("VertexCount", 48),
                      tag("ViewingAngle", 0), tag("ViewingAngle_Fixed", sweep),
                      radius_of("Outer", outer), radius_of("Inner", inner),
                      tag("CenterRatio_Fixed", ratio),
                      rgba("OuterColor_Fixed", clear), rgba("CenterColor_Fixed", color),
                      rgba("InnerColor_Fixed", clear)))
    else:
        drawing = tag("DrawingValues", tag("Type", 0))
    return tag("Node", common, location, rotation, scaling, generation, renderer, drawing,
               tag("Name", name), tag("Children", *children))


def project(nodes, end_frame):
    return ('<?xml version="1.0" encoding="utf-8"?>\n' + tag(
        "EffekseerProject", tag("Root", tag("Name", "Root"), tag("Children", *nodes)),
        tag("ToolVersion", "1.50"), tag("Version", 3), tag("StartFrame", 0), tag("EndFrame", end_frame),
        tag("IsLoop", "False")))


# The palette: warm amber against deep indigo. Nothing is pure white.
AMBER = (255, 168, 74, 255)
EMBER = (214, 82, 34, 255)
CREAM = (255, 222, 170, 220)
INDIGO = (92, 86, 214, 255)
VIOLET = (158, 112, 230, 255)
ASH = (38, 32, 62, 215)


def fade(c, a=0):
    return c[:3] + (a,)


def effects():
    def flash(color, size, life=7, start=0):
        return node("Flash", "sprite", life, texture="flash.png", color=color, color_end=fade(color),
                    size=(size * 0.55, size), angle=0, angle_spread=180, start=start)

    def halo(color, size, life=12, start=0):
        return node("Halo", "sprite", life, texture="glow.png", color=fade(color, 150), color_end=fade(color),
                    size=(size * 0.6, size), start=start)

    def shock(color, radius, life=18, start=0, width=0.3):
        return node("Shock", "ring", life, texture="brush.png", color=fade(color, 170), start=start, fade_out=life - 4,
                    ring={"outer": (radius * 0.3, radius), "inner": (0.02, radius * (1 - width)), "mid": 0.85})

    def dust(color, count, size, speed, life=30, start=0, additive=False):
        return node("Smoke", "sprite", life, count=count, every=0.35, texture="smoke.png", additive=additive,
                    color=color, color_end=fade(color), size=(size * 0.45, size * 1.6), angle=0, angle_spread=180,
                    spin=0.8, velocity=(0, 0.006, 0), speed_spread=(speed, speed * 0.6, speed), radius=0.12,
                    fade_in=2, fade_out=int(life * 0.65), life_spread=6, start=start)

    def debris(color, count, size, speed, life=24, start=0):
        return node("Debris", "sprite", life, count=count, every=0, texture="debris.png", additive=False,
                    color=color, color_end=color, size=(size, size * 0.6), angle=0, angle_spread=180, spin=11,
                    velocity=(0, speed * 0.6, 0), speed_spread=(speed, speed * 0.8, speed), gravity=speed * 0.11,
                    radius=0.08, fade_out=7, life_spread=8, start=start)

    ROCK = (128, 104, 90, 255)
    BLOOD = (120, 8, 14, 235)
    SOOT = (84, 72, 88, 210)
    return {
        "impact": ([dust(SOOT, 7, 0.8, 0.022, 28), debris(ROCK, 16, 0.21, 0.055), halo(EMBER, 1.3, 9),
                    flash(CREAM, 1.5, 6)], 45),
        "crit": ([dust(SOOT, 12, 1.2, 0.035, 40), debris(ROCK, 30, 0.24, 0.075, 30), halo(EMBER, 2.4, 16), flash(CREAM, 2.8, 9), flash(AMBER, 1.6, 9, 5),
                  dust((90, 30, 20, 150), 5, 0.7, 0.02, 30, 3)], 60),
        "hurt": ([dust((52, 3, 8, 235), 9, 0.95, 0.028, 30), debris((70, 6, 10, 255), 18, 0.13, 0.065, 22),
                  halo(BLOOD, 1.7, 12), flash((255, 90, 60, 255), 1.5, 6)], 45),
        "break": ([dust(ASH, 9, 1.0, 0.03, 36, 1), debris((150, 160, 215, 255), 34, 0.15, 0.08, 32),
                   halo(INDIGO, 2.2, 18), flash((220, 228, 255, 255), 2.5, 9)], 60),
        "parry": ([flash((255, 240, 205, 255), 1.9, 6), halo(AMBER, 1.0, 9)], 40),
        "spell_cast": ([halo(VIOLET, 1.2, 24), dust((70, 50, 150, 130), 8, 0.45, 0.012, 24, 0)], 60),
        "spell_hit": ([dust((28, 8, 48, 230), 10, 1.0, 0.025, 36), debris((46, 22, 70, 255), 14, 0.14, 0.055),
                       halo(VIOLET, 1.9, 16), flash((222, 200, 255, 255), 1.9, 8)], 60),
        "snuff": ([dust(ASH, 26, 1.0, 0.016, 55),
                   node("Motes", "sprite", 40, count=14, every=1, texture="glow.png", color=AMBER, color_end=fade(EMBER),
                        size=(0.08, 0.01), velocity=(0, 0.018, 0), speed_spread=(0.015, 0.012, 0.015), radius=0.35)], 90),
        "eclipse": ([node("Core", "sprite", 100, texture="glow.png", additive=False, color=(8, 5, 20, 255),
                          color_end=(8, 5, 20, 255), size=(0.3, 3.0), fade_out=14, ztest=False),
                     node("Corona", "ring", 100, texture="brush.png", color=VIOLET, spin=2, angle=0, fade_in=10,
                          fade_out=20, ztest=False, ring={"outer": (0.4, 1.55), "inner": (0.2, 1.05), "mid": 0.35}),
                     node("Rim", "ring", 100, texture="brush.png", color=AMBER, spin=-3, angle=0, fade_in=14,
                          fade_out=16, ztest=False, ring={"outer": (0.3, 1.2), "inner": (0.22, 1.02), "mid": 0.4}),
                     flash(CREAM, 4.0, 14, 78), shock(AMBER, 3.6, 24, 78, 0.1),
                     dust(SOOT, 16, 1.6, 0.05, 50, 79), debris(ROCK, 40, 0.22, 0.1, 40, 78)], 140),
    }


def main():
    tool = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/Documents/Effekseer153e/app/Tool/Effekseer.exe")
    textures()
    for name, (nodes, frames) in effects().items():
        source = os.path.join(HERE, name + ".efkproj")
        with open(source, "w", encoding="utf-8") as f:
            f.write(project(nodes, frames))
        subprocess.run([tool, "-cui", "-in", source, "-o", os.path.join(HERE, name + ".efkefc")], check=True, timeout=90)
        print(name, os.path.getsize(os.path.join(HERE, name + ".efkefc")))


if __name__ == "__main__":
    main()
