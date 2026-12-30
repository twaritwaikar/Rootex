"""Draws the combat HUD's art into ui/img: the shards of the timing lane. Original art, standard library only.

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
    lane()
    print("combat art written to", OUT)


if __name__ == "__main__":
    main()
