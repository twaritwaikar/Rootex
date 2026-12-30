"""Draws the combat HUD's cut-out art into ui/img: the hero's arm and clenching hand (the torn paper
of the opening cinematic) and the shards of the timing lane. Original art, standard library only (about half a minute).

Run from anywhere: python game/stealth/ui/gen_combat_art.py

Units are the design pixels of ui/build.py; images are drawn at SCALE times that. The arm and hand
are full colour, the lane shapes white so that battle/ui.lua can tint them.
"""
import math
import os
import random
import struct
import sys
import zlib

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))
import gen_opening_art as art

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "img")
SCALE = 1.5
FRAMES = 16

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


# Cut-outs ---------------------------------------------------------------------
# The same torn paper as the opening cinematic (tools/gen_opening_art.py), each piece drawn on a
# canvas of its own size and laid on the sheet.


class Sheet:
    def __init__(self, w, h, seed):
        self.w, self.h = int(w * SCALE), int(h * SCALE)
        self.rng = random.Random(seed)
        self.px = [(0.0, 0.0, 0.0, 0.0)] * (self.w * self.h)

    def over(self, i, colour, a):
        r, g, b, under = self.px[i]
        out = a + under * (1 - a)
        if out <= 0:
            return
        k = under * (1 - a)
        self.px[i] = ((colour[0] * a + r * k) / out, (colour[1] * a + g * k) / out,
                      (colour[2] * a + b * k) / out, out)

    def cut(self, polygons, colour, edge=art.INK, border=2.2, rough=1.3, shadow=0.55, drop=(3, 5), **paint):
        """One piece: its shadow, its torn rim and the printed face. polygons are in design units."""
        points = [[(x * SCALE, y * SCALE) for x, y in p] for p in polygons]
        xs, ys = [q[0] for p in points for q in p], [q[1] for p in points for q in p]
        pad = int(border * SCALE) + 30
        x0, y0 = int(min(xs)) - pad, int(min(ys)) - pad
        piece = art.Canvas(int(max(xs)) - x0 + pad, int(max(ys)) - y0 + pad, self.rng.randrange(1 << 30))
        local = [[(x - x0, y - y0) for x, y in p] for p in points]
        border = int(border * SCALE + 0.5)
        if shadow:
            core = art.mask(piece.w, piece.h, local)
            piece.shadow(art.dilate(core, piece.w, piece.h, border) if border else core,
                         int(drop[0] * SCALE), int(drop[1] * SCALE), shadow)
        piece.cut(local, colour, edge=edge, border=border, rough=rough * SCALE, shadow=False, **paint)
        for j in range(max(0, -y0), min(piece.h, self.h - y0)):
            for i in range(max(0, -x0), min(piece.w, self.w - x0)):
                k = j * piece.w + i
                if piece.a[k] > 0:
                    self.over((j + y0) * self.w + i + x0, (piece.r[k], piece.g[k], piece.b[k]), piece.a[k])

    def line(self, p0, p1, w0, w1, colour, alpha=1.0):
        """A tapering sliver."""
        dx, dy = p1[0] - p0[0], p1[1] - p0[1]
        length = math.hypot(dx, dy) or 1
        nx, ny = -dy / length, dx / length
        self.cut([[(p0[0] + nx * w0 / 2, p0[1] + ny * w0 / 2), (p1[0] + nx * w1 / 2, p1[1] + ny * w1 / 2),
                   (p1[0] - nx * w1 / 2, p1[1] - ny * w1 / 2), (p0[0] - nx * w0 / 2, p0[1] - ny * w0 / 2)]],
                 colour, border=0, rough=0.0, shadow=0, alpha=alpha)

    def save(self, name):
        png(name, self.w, self.h, self.px)


def silhouette(source, name, grow=0):
    """The white shape of a sheet, for the flash."""
    w, h = source.w, source.h
    alpha = [p[3] for p in source.px]
    if grow:
        alpha = art.dilate(alpha, w, h, grow)
    png(name, w, h, [(255, 255, 255, a) for a in alpha])


# The hero's left hand, from behind ---------------------------------------------

# Colours of her model's glove and sleeve (game/assets/models/player), lifted to read as printed card
GLOVE = (50, 38, 56)
GLOVE_HI = (82, 62, 90)
GLOVE_DEEP = (26, 18, 32)
BRASS = (178, 146, 70)
BROWN = (112, 64, 42)
SILVER = (188, 186, 196)
SASH = (148, 26, 36)
BONE = art.BONE

# The hand's sheet lies over the arm's (battle/ui.lua and build.py place them): wrist at HAND_H - 20
HAND_W, HAND_H = 340, 400
ARM_H = 260


def dots(colour, cell=7, top=0.0, bottom=0.42):
    return {"dots": (cell * SCALE, top, bottom), "dot_color": colour}


def mix(a, b, t):
    return a + (b - a) * t


def frame(base, angle):
    """Points of a limb, as distance along it and across it."""
    ux, uy = math.sin(angle), -math.cos(angle)

    def at(along, across):
        return (base[0] + ux * along - uy * across, base[1] + uy * along + ux * across)

    return at


def finger_shapes(base, angle, length, width, k):
    """Lean, with knotted joints and a sharp tip. Curling takes it away from us, so it draws in."""
    at = frame(base, angle)
    curl, seg = 0.0, []
    for share, bend in ((0.43, 80.0), (0.33, 100.0), (0.24, 55.0)):
        curl += math.radians(bend) * k
        seg.append(length * share * max(0.0, math.cos(curl)))
    w = width / 2
    first = max(seg[0], 4)
    second, third = first + seg[1], first + seg[1] + seg[2]
    shapes = [[at(-22, -w), at(first * 0.45, -w * 0.7), at(first - 5, -w * 0.94), at(first + 4, -w * 0.72),
               at(first + 4, w * 0.6), at(first - 4, w * 0.9), at(first * 0.45, w * 0.66), at(-22, w)]]
    if seg[1] > 4:
        shapes.append([at(first - 3, -w * 0.74), at(first + seg[1] * 0.5, -w * 0.52), at(second - 3, -w * 0.7),
                       at(second + 3, -w * 0.5), at(second + 3, w * 0.46), at(second - 4, w * 0.66),
                       at(first + seg[1] * 0.5, w * 0.5), at(first - 3, w * 0.64)])
    if seg[2] > 3:
        shapes.append([at(second - 2, -w * 0.52), at(third - 9, -w * 0.46), at(third + 9, -w * 0.02),
                       at(third - 3, w * 0.3), at(third - 13, w * 0.48), at(second - 2, w * 0.48)])
    return shapes


def knuckle_shape(base, angle, width, k):
    at = frame(base, angle)
    w, h = width / 2, 7 + 19 * k
    return [at(-18, -w * 0.55), at(h * 0.25, -w * 0.86), at(h, -w * 0.12), at(h * 0.45, w * 0.3),
            at(h * 0.55, w * 0.78), at(-12, w * 0.7), at(-30, 0)]


# little finger to index: knuckle, lean, length, width
FINGERS = (((102, 226), -20.0, 122, 31), ((139, 199), -8.0, 160, 36),
           ((182, 188), 1.0, 176, 38), ((225, 201), 11.0, 154, 37))
PALM = [(122, 388), (112, 348), (90, 296), (82, 236), (104, 212), (122, 214), (140, 190), (160, 204), (184, 180),
        (204, 200), (228, 192), (246, 218), (250, 262), (236, 310), (214, 348), (208, 388)]


def hand(t, name):
    """t is 0 open to 1 clenched."""
    fingers = []
    for n, (base, lean, length, width) in enumerate(FINGERS):
        k = max(0.0, min(1.0, t * 1.15 - (3 - n) * 0.05))
        # drawn together and down as it tightens
        base = (base[0] + (165 - base[0]) * 0.14 * k, base[1] + 24 * k)
        angle = math.radians(lean * (1 - 0.75 * k))
        fingers.append((base, angle, width, k, finger_shapes(base, angle, length, width * (1 + 0.08 * k), k)))

    # the thumb, on the inner side, closing up against the fist
    k = max(0.0, min(1.0, t * 1.25 - 0.25))
    root = (222, 334)
    a1, a2 = math.radians(mix(52, 12, k)), math.radians(mix(24, -14, k))
    at1 = frame(root, a1)
    mid = at1(88, 0)
    at2 = frame(mid, a2)
    reach = mix(70, 52, k)
    thumb = [[at1(-18, -30), at1(34, -27), at1(82, -20), at1(96, -8), at1(90, 17), at1(62, 17), at1(20, 33),
              at1(-22, 24)],
             [at2(-8, -17), at2(reach * 0.45, -12), at2(reach - 8, -12), at2(reach + 15, 2), at2(reach - 6, 10),
              at2(reach * 0.45, 12), at2(-8, 17)]]
    knuckles = [knuckle_shape((base[0], base[1] + 5), angle, width, k) for base, angle, width, k, _ in fingers]

    s = Sheet(HAND_W, HAND_H, 31)
    everything = [PALM] + [p for f in fingers for p in f[4]] + thumb + knuckles
    # the whole hand as one card: the wide torn rim and the drop shadow of the cinematic
    s.cut(everything, GLOVE_DEEP, edge=BONE, border=5, rough=2.2, drop=(7, 9))
    # then the layers pasted on it
    for base, angle, width, k, shapes in fingers:
        for i, shape in enumerate(shapes):
            s.cut([shape], GLOVE_HI if i != 1 else GLOVE, **dots(GLOVE_DEEP, 6, 0.1, 0.5))
    s.cut([PALM], GLOVE, rough=1.6, **dots(GLOVE_DEEP, 8, 0.0, 0.55))
    # tendons standing under the leather
    for (base, angle, width, k, _), x in zip(fingers, (134, 150, 168, 186)):
        s.line((x, 366), (base[0], base[1] + 14), 4, 9 + 4 * k, GLOVE_HI)
        s.line((x + 5, 364), (base[0] + 6, base[1] + 16), 2, 4, GLOVE_DEEP)
    for (base, angle, width, k, _), shape in zip(fingers, knuckles):
        s.cut([shape], GLOVE_HI, rough=1.0, drop=(2, 5))
        at = frame(base, angle)
        s.line(at(2 + 12 * k, -width * 0.3), at(6 + 14 * k, width * 0.05), 1, 4, BONE, 0.25 + 0.5 * k)
    for i, shape in enumerate(thumb):
        s.cut([shape], GLOVE if i == 0 else GLOVE_HI, **dots(GLOVE_DEEP, 6, 0.05, 0.45))
    # the brass plate riveted to the back of her glove
    s.cut([[(116, 268), (150, 250), (166, 236), (184, 252), (220, 262), (202, 304), (172, 332), (156, 318),
            (132, 308)]], BRASS, edge=art.INK, rough=1.0, **dots((112, 86, 40), 7, 0.0, 0.5))
    s.line((166, 244), (170, 322), 5, 2, (226, 198, 118))
    for x, y in ((130, 272), (206, 267), (192, 301), (140, 300)):
        s.cut([art.ellipse(x, y, 4.5, 4.5, 8)], SILVER, border=1.5, rough=0.2, shadow=0.4, drop=(1, 2))
    # the buckled wrist band
    s.cut([[(108, 344), (222, 332), (228, 362), (106, 376)]], BROWN, **dots((66, 34, 24), 6, 0.0, 0.45))
    s.cut([[(146, 338), (186, 334), (189, 369), (149, 373)]], SILVER, rough=0.6)
    s.cut([[(156, 348), (176, 346), (177, 359), (157, 361)]], BROWN, border=1.5, rough=0.3, shadow=0)
    s.line((150, 355), (184, 351), 4, 2, art.INK)
    s.cut([[(112, 374), (134, 380), (152, 372), (176, 382), (196, 371), (220, 378), (216, 398), (116, 400)]],
          SASH, **dots((86, 12, 24), 6, 0.1, 0.5))
    s.save(name)
    return s


def arm():
    s = Sheet(HAND_W, ARM_H, 47)
    sleeve = [(112, -14), (214, -14), (226, 50), (258, 118), (248, 136), (278, 270), (48, 270), (78, 150),
              (66, 132), (100, 52)]
    s.cut([sleeve], GLOVE, edge=BONE, border=5, rough=2.4, drop=(7, 9), **dots(GLOVE_DEEP, 9, 0.0, 0.55))
    s.cut([[(166, -10), (206, -10), (222, 92), (196, 262), (170, 262)]], GLOVE_HI, border=0, rough=2.0, shadow=0)
    # her sash wound under the wrist, the torn end hanging
    wrap = [(108, 6), (130, 16), (150, 4), (178, 14), (216, 0), (222, 36), (196, 46), (176, 38), (148, 52), (124, 42),
            (104, 52)]
    s.cut([wrap], SASH, **dots((86, 12, 24), 6, 0.0, 0.45))
    s.cut([[(214, 24), (244, 44), (270, 122), (252, 108), (252, 140), (232, 92), (216, 60)]], SASH)
    # gold piping and two buckled straps
    s.line((110, 56), (68, 256), 3, 7, BRASS)
    s.line((218, 52), (260, 256), 3, 7, BRASS)
    for y in (88, 168):
        x0, x1 = 88 - y * 0.18, 238 + y * 0.18
        s.cut([[(x0, y), (x1, y - 16), (x1 + 4, y + 12), (x0 - 2, y + 28)]], BROWN, **dots((66, 34, 24), 6, 0.0, 0.45))
        s.cut([[(128, y + 1), (172, y - 4), (175, y + 25), (131, y + 30)]], SILVER, rough=0.6)
        s.cut([[(139, y + 8), (163, y + 5), (164, y + 17), (140, y + 20)]], BROWN, border=1.5, rough=0.3, shadow=0)
    s.save("arm")


def shard_of(w, h, points, sheet):
    sheet.cut([points], (255, 255, 255), border=0, rough=0.8, shadow=0, texture=0.0)


def reactions():
    """What the Break gauge does to the hand: white, tinted and faded in by battle/ui.lua."""
    s = Sheet(HAND_W, HAND_H, 5)
    rng = random.Random(5)
    for start, heading in (((168, 280), -2.4), ((168, 280), -0.5), ((168, 280), 1.4), ((168, 280), 2.7),
                           ((122, 232), -1.9), ((220, 234), -1.1)):
        here = start
        for i in range(5):
            a = heading + rng.uniform(-0.8, 0.8)
            step = rng.uniform(12, 24)
            next_ = (here[0] + math.cos(a) * step, here[1] + math.sin(a) * step)
            s.line(here, next_, 7 - i, 6 - i, (255, 255, 255))
            here = next_
    s.save("hand_cracks")
    s = Sheet(HAND_W, HAND_H, 6)
    for i in range(17):
        a = math.radians(140 + i * 16.3 + rng.uniform(-5, 5))
        outer, spread = rng.uniform(128, 176), math.radians(rng.uniform(4, 8))

        def at(angle, r):
            return (165 + math.cos(angle) * r, 272 + math.sin(angle) * r)

        shard_of(HAND_W, HAND_H, [at(a - spread, 84), at(a + 0.05, outer), at(a + spread, 84)], s)
    s.save("hand_spikes")


# The timing lane --------------------------------------------------------------

# A shard flying towards +x: a barbed head with a torn tail
FANG = [(250, 128), (134, 22), (142, 78), (6, 52), (66, 104), (26, 128), (70, 152), (12, 206), (142, 178), (134, 234)]


def white(name, sdf, w, h, fn):
    px = []
    for j in range(h):
        for i in range(w):
            x, y = i + 0.5, j + 0.5
            px.append((255, 255, 255, max(0.0, min(1.0, fn(sdf(x, y), x, y)))))
    png(name, w, h, px)


def lane():
    fang = polygon(FANG)
    torn = lambda x, y: (noise(x / 6.0, y / 6.0) - 0.5) * 5
    white("fang", fang, 256, 256, lambda d, x, y: 0.5 - (d + torn(x, y)))
    # the same shape hollow: where the shard has to be when you press
    white("fang_gate", fang, 256, 256,
          lambda d, x, y: min(0.5 - (d - 9 + torn(x, y)), 0.5 + (d + 3)))
    # its inner facet, scored like a printed crease
    core = polygon([(226, 128), (146, 54), (156, 100), (78, 92), (112, 128), (78, 164), (156, 156), (146, 202)])
    white("fang_core", core, 256, 256,
          lambda d, x, y: (0.5 - d) * (1.0 if (x + y) % 14 < 10 else 0.55))


def main():
    os.makedirs(OUT, exist_ok=True)
    arm()
    reactions()
    for i in range(FRAMES):
        closed = hand(i / (FRAMES - 1), "hand_%02d" % i)
    silhouette(closed, "hand_flash", grow=int(4 * SCALE))
    lane()
    print("combat art written to", OUT)


if __name__ == "__main__":
    main()
