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

    def smoke(u, v):
        f = n(u * 3 + 20, v * 3 + 20) * 0.65 + n(u * 8, v * 8) * 0.35
        return (1 - math.hypot(u, v) - (0.55 - f) * 0.9) * 2.2 * f

    png("smoke.png", 128, smoke)

    # A jagged ray pointing up from the bottom edge
    png("ray.png", 128, lambda u, v: (1 - abs(u) / max(0.02, (v + 1) / 2 * 0.8)) * 2.5 * min(1, (v + 1) * 1.5))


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


def rgba_range(name, c):
    return tag(name, *[rand(k, int(v)) for k, v in zip("RGBA", c)])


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
    renderer = tag("RendererCommonValues",
                   tag("ColorTexture", "textures/" + texture) if texture else None,
                   tag("AlphaBlend", 2 if additive else 1),
                   None if ztest else tag("ZTest", "False"),
                   tag("ZWrite", "False"),
                   tag("FadeInType", 1) + tag("FadeIn", tag("Frame", fade_in)) if fade_in else None,
                   tag("FadeOutType", 1) + tag("FadeOut", tag("Frame", fade_out)) if fade_out else None)
    end = color_end or color
    if kind == "sprite":
        corners = None
        if raise_quad:  # pivot at the bottom edge
            corners = tag("Position", 1) + "".join(
                tag("Position_Fixed_" + k, tag("X", x), tag("Y", y))
                for k, x, y in (("LL", -0.5, 0), ("LR", 0.5, 0), ("UL", -0.5, 1), ("UR", 0.5, 1)))
        drawing = tag("DrawingValues", tag("Type", 2), tag("Sprite",
                      tag("Billboard", billboard), tag("ColorAll", 2),
                      tag("ColorAll_Easing", rgba_range("Start", color), rgba_range("End", end)),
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
    def flash(color, size, life=10, start=0):
        return node("Flash", "sprite", life, texture="flare.png", color=color, color_end=fade(color),
                    size=(size * 0.6, size), start=start)

    def halo(color, size, life=18, start=0):
        return node("Halo", "sprite", life, texture="glow.png", color=fade(color, 130), color_end=fade(color),
                    size=(size * 0.7, size), start=start)

    def shock(color, radius, life=18, start=0, width=0.3):
        return node("Shock", "ring", life, texture="brush.png", color=fade(color, 210), start=start, fade_out=life - 4,
                    ring={"outer": (radius * 0.3, radius), "inner": (0.02, radius * (1 - width)), "mid": 0.8})

    def rays(color, count, length, life=12, start=0):
        return node("Rays", "sprite", life, count=count, every=0, texture="ray.png", color=color,
                    color_end=fade(color), size=(length * 0.55, length), angle=0, angle_spread=180,
                    fade_out=life - 2, start=start, raise_quad=True, life_spread=3)

    def dust(color, count, size, speed, life=36, start=0, additive=False):
        return node("Smoke", "sprite", life, count=count, every=0.4, texture="smoke.png", additive=additive,
                    color=color, color_end=fade(color), size=(size * 0.5, size * 1.5), angle=0, angle_spread=180,
                    velocity=(0, 0.006, 0), speed_spread=(speed, speed * 0.6, speed), radius=0.15,
                    fade_in=3, fade_out=20, life_spread=8, start=start)

    def crescent(color, radius, sweep, width, angle, spin, life, start=0):
        return node("Crescent", "ring", life, texture="brush.png", color=color, start=start, angle=angle, spin=spin,
                    fade_in=2, fade_out=int(life * 0.6),
                    ring={"outer": (radius * 0.85, radius * 1.1), "inner": (radius * (0.85 - width), radius * (1.1 - width * 0.5)),
                          "sweep": sweep, "mid": 0.75})

    return {
        "impact": ([flash(CREAM, 1.3, 8), halo(AMBER, 1.6, 12), rays(AMBER, 7, 0.9, 11),
                    shock(EMBER, 0.95, 16)], 40),
        "slash": ([crescent(AMBER, 1.15, 160, 0.4, 25, -13, 15), crescent(CREAM, 1.12, 120, 0.12, 40, -14, 11),
                   crescent(fade(EMBER, 200), 1.35, 180, 0.2, 10, -10, 18, 1)], 40),
        "crit": ([flash(CREAM, 2.4, 11), halo(EMBER, 2.6, 22), rays(AMBER, 14, 1.9, 15),
                  shock(AMBER, 1.8, 20), shock(EMBER, 2.5, 28, 4, 0.18),
                  crescent(CREAM, 1.5, 110, 0.1, -35, -3, 14, 2), dust(ASH, 8, 0.8, 0.02, 34, 3)], 60),
        "break": ([flash(CREAM, 2.0, 10), rays(VIOLET, 11, 1.7, 18), shock(VIOLET, 2.2, 24),
                   shock(INDIGO, 1.4, 20, 6, 0.5), dust(ASH, 6, 0.7, 0.018, 30, 2)], 60),
        "parry": ([flash(CREAM, 2.0, 9), flash((150, 170, 255, 220), 1.3, 14, 2), shock((170, 180, 255, 255), 1.2, 14, 0, 0.12),
                   rays(CREAM, 5, 1.0, 9)], 40),
        "spell_cast": ([halo(VIOLET, 1.4, 24),
                        node("Draw", "ring", 24, texture="brush.png", color=VIOLET, spin=9, angle=0, fade_in=8, fade_out=8,
                             ring={"outer": (1.2, 0.35), "inner": (0.9, 0.2), "sweep": 290, "mid": 0.6}),
                        dust(fade(INDIGO, 120), 6, 0.45, 0.012, 24, 0, True)], 60),
        "spell_hit": ([flash((222, 200, 255, 230), 1.8, 10), halo(VIOLET, 2.2, 20), rays(VIOLET, 9, 1.4, 15),
                       shock(INDIGO, 1.7, 22), crescent(VIOLET, 1.0, 230, 0.3, 90, -9, 22, 2),
                       dust((60, 40, 110, 200), 8, 0.8, 0.015, 36, 2)], 60),
        "snuff": ([dust(ASH, 26, 1.0, 0.016, 55), shock((70, 60, 130, 255), 1.6, 26, 0, 0.6),
                   node("Motes", "sprite", 40, count=14, every=1, texture="glow.png", color=AMBER, color_end=fade(EMBER),
                        size=(0.14, 0.02), velocity=(0, 0.02, 0), speed_spread=(0.015, 0.012, 0.015), radius=0.35)], 90),
        "eclipse": ([node("Core", "sprite", 100, texture="glow.png", additive=False, color=(8, 5, 20, 255),
                          color_end=(8, 5, 20, 255), size=(0.3, 3.0), fade_out=14, ztest=False),
                     node("Corona", "ring", 100, texture="brush.png", color=VIOLET, spin=2, angle=0, fade_in=10,
                          fade_out=20, ztest=False, ring={"outer": (0.4, 1.55), "inner": (0.2, 1.05), "mid": 0.35}),
                     node("Rim", "ring", 100, texture="brush.png", color=AMBER, spin=-3, angle=0, fade_in=14,
                          fade_out=16, ztest=False, ring={"outer": (0.3, 1.2), "inner": (0.22, 1.02), "mid": 0.4}),
                     flash(CREAM, 4.0, 16, 78), shock(AMBER, 3.6, 30, 78, 0.22), shock(VIOLET, 2.8, 30, 82, 0.4),
                     rays(AMBER, 16, 3.0, 22, 78)], 140),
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
