"""Draws the combat HUD's art into ui/img: the effects over the first-person hand and the shards of the
timing lane. Original art, standard library only.

Run from anywhere: python game/stealth/ui/gen_combat_art.py

The images are white so that battle/ui.lua can tint them.
"""
import math
import os
import random
import struct
import zlib

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "img")

def png(name, w, h, pixels):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            r, g, b, a = pixels[y * w + x]
            raw += bytes((int(min(255, r)), int(min(255, g)), int(min(255, b)), int(min(1.0, a) * 255 + 0.5)))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    with open(os.path.join(OUT, name + ".png"), "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))


# Distance fields --------------------------------------------------------------

def polygon(points):
    edges = list(zip(points, points[1:] + points[:1]))

    def sdf(x, y):
        best, inside = 1e18, False
        for (x0, y0), (x1, y1) in edges:
            dx, dy = x1 - x0, y1 - y0
            t = max(0.0, min(1.0, ((x - x0) * dx + (y - y0) * dy) / (dx * dx + dy * dy or 1e-6)))
            d = (x - x0 - dx * t) ** 2 + (y - y0 - dy * t) ** 2
            if d < best:
                best = d
            if (y0 <= y) != (y1 <= y) and x < x0 + (y - y0) / dy * dx:
                inside = not inside
        return -math.sqrt(best) if inside else math.sqrt(best)

    xs, ys = [p[0] for p in points], [p[1] for p in points]
    sdf.box = (min(xs), min(ys), max(xs), max(ys))
    return sdf


_rng = random.Random(23)
_LATTICE = [_rng.random() for _ in range(64 * 64)]


def noise(x, y):
    ix, iy = int(math.floor(x)), int(math.floor(y))
    fx, fy = x - ix, y - iy
    fx, fy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)

    def at(i, j):
        return _LATTICE[(j % 64) * 64 + i % 64]

    a = at(ix, iy) + (at(ix + 1, iy) - at(ix, iy)) * fx
    b = at(ix, iy + 1) + (at(ix + 1, iy + 1) - at(ix, iy + 1)) * fx
    return a + (b - a) * fy


def white(name, w, h, fn):
    """A white shape, its alpha from fn(x, y), so that battle/ui.lua can tint it."""
    px = []
    for j in range(h):
        for i in range(w):
            px.append((255, 255, 255, max(0.0, min(1.0, fn(i + 0.5, j + 0.5)))))
    png(name, w, h, px)


def shape(name, points, size, tear=2.0):
    """A torn polygon."""
    sdf = polygon(points)
    white(name, size, size, lambda x, y: 0.5 - (sdf(x, y) + (noise(x / 5.0, y / 5.0) - 0.5) * tear))


# What plays over the first-person hand (battle/hand.lua)
def hand_effects():
    def glow(x, y):
        r = math.hypot(x - 64, y - 64) / 64
        return max(0.0, 1 - r) ** 1.8 * (0.85 + 0.3 * noise(x / 9.0, y / 9.0))

    white("hand_glow", 128, 128, glow)
    star = [(32, 2), (37, 25), (62, 32), (37, 39), (32, 62), (27, 39), (2, 32), (27, 25)]
    shape("hand_mote", star, 64)
    shape("hand_thorn", [(2, 26), (20, 30), (26, 20), (31, 30), (62, 32), (34, 36), (28, 46), (22, 36)], 64)

    def ring(x, y):
        dx, dy = x - 128, y - 128
        angle = math.atan2(dy, dx)
        teeth = 9 * abs((angle * 11 / math.pi) % 2 - 1)
        r = math.hypot(dx, dy) - 104 - teeth
        return 0.5 - (abs(r) - 4 - 5 * noise(angle * 6, 3.0))

    white("hand_ring", 256, 256, ring)

    # a sigil: two rings, a triangle and ticks of script between them
    def sigil(x, y):
        dx, dy = x - 64, y - 64
        r, angle = math.hypot(dx, dy), math.atan2(dy, dx)
        a = max(2.2 - abs(r - 60), 1.6 - abs(r - 46), 1.4 - abs(r - 9))
        if 49 < r < 57:
            n = int((angle + math.pi) / (2 * math.pi) * 24)
            part = ((angle + math.pi) / (2 * math.pi) * 24) % 1
            mark = abs(part - 0.5) < 0.12 if n % 3 else abs(part - 0.5 - (r - 53) / 12) < 0.16
            a = max(a, 1.0 if mark else 0.0)
        for k in range(3):
            turn = k * 2 * math.pi / 3 - math.pi / 2
            px, py = math.cos(turn), math.sin(turn)
            # the sides of a triangle inscribed in the inner ring
            if r < 46:
                a = max(a, 1.5 - abs(-(dx * px + dy * py) - 23))
        return a

    white("hand_sigil", 128, 128, sigil)

    # the glass the counter punches through
    rng = random.Random(7)
    lines = []
    for n in range(13):
        angle = n * 2 * math.pi / 13 + rng.uniform(-0.2, 0.2)
        point, length = (192.0, 192.0), rng.uniform(100, 188)
        for k in range(4):
            angle2 = angle + rng.uniform(-0.3, 0.3)
            step = length / 4
            end = (point[0] + math.cos(angle2) * step, point[1] + math.sin(angle2) * step)
            lines.append((point, end, 5.0 * (1 - k / 4) + 0.8))
            if rng.random() < 0.4:
                side = angle2 + rng.choice((-1, 1)) * rng.uniform(0.7, 1.2)
                lines.append((end, (end[0] + math.cos(side) * step * 0.7, end[1] + math.sin(side) * step * 0.7), 1.6))
            point = end
    px = [(255, 255, 255, 0.0)] * (384 * 384)
    for (x0, y0), (x1, y1), width in lines:
        dx, dy = x1 - x0, y1 - y0
        for j in range(max(0, int(min(y0, y1) - 6)), min(384, int(max(y0, y1) + 7))):
            for i in range(max(0, int(min(x0, x1) - 6)), min(384, int(max(x0, x1) + 7))):
                t = max(0.0, min(1.0, ((i - x0) * dx + (j - y0) * dy) / (dx * dx + dy * dy)))
                a = max(0.0, min(1.0, width / 2 + 0.5 - math.hypot(i - x0 - dx * t, j - y0 - dy * t)))
                if a > px[j * 384 + i][3]:
                    px[j * 384 + i] = (255, 255, 255, a)
    png("hand_crack", 384, 384, px)


# A shard flying towards +x: a barbed head with a torn tail
FANG = [(250, 128), (134, 22), (142, 78), (6, 52), (66, 104), (26, 128), (70, 152), (12, 206), (142, 178), (134, 234)]


def lane():
    fang = polygon(FANG)
    torn = lambda x, y: (noise(x / 6.0, y / 6.0) - 0.5) * 5
    white("fang", 256, 256, lambda x, y: 0.5 - (fang(x, y) + torn(x, y)))
    # the same shape hollow: where the shard has to be when you press
    white("fang_gate", 256, 256,
          lambda x, y: min(0.5 - (fang(x, y) - 9 + torn(x, y)), 0.5 + (fang(x, y) + 3)))
    # its inner facet, scored like a printed crease
    core = polygon([(226, 128), (146, 54), (156, 100), (78, 92), (112, 128), (78, 164), (156, 156), (146, 202)])
    white("fang_core", 256, 256,
          lambda x, y: (0.5 - core(x, y)) * (1.0 if (x + y) % 14 < 10 else 0.55))


def main():
    os.makedirs(OUT, exist_ok=True)
    hand_effects()
    lane()
    print("combat art written to", OUT)


if __name__ == "__main__":
    main()
