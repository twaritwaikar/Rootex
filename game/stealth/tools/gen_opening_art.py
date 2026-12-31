"""Draws the opening cinematic's paper cut-outs into ui/opening and lays them out in ui/opening.rml.

Run from anywhere: python game/stealth/tools/gen_opening_art.py (standard library only, a few minutes).
The motion is not here: it is authored in sequences/opening.seq.json.
"""
import math
import os
import random
import struct
import zlib

UI = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "ui")
OUT = os.path.join(UI, "opening")
SUB = 3

INK = (15, 12, 16)
PLUM = (48, 26, 46)
NIGHT = (27, 22, 38)
SEA = (22, 30, 46)
BONE = (232, 222, 200)
AMBER = (255, 176, 46)
ROSE = (255, 77, 109)
WINE = (112, 24, 48)
SAND = (201, 169, 122)
ICE = (176, 214, 236)
STEEL = (100, 90, 92)


# ------------------------------------------------------------------ raster
def mask(w, h, polygons):
    """Antialiased union of polygons as a list of floats."""
    out = [0.0] * (w * h)
    for points in polygons:
        ys = [p[1] for p in points]
        edges = list(zip(points, points[1:] + points[:1]))
        for y in range(max(0, int(min(ys))), min(h, int(max(ys)) + 1)):
            row = [0.0] * w
            touched = False
            for s in range(SUB):
                py = y + (s + 0.5) / SUB
                xs = sorted(x0 + (py - y0) / (y1 - y0) * (x1 - x0)
                            for (x0, y0), (x1, y1) in edges if (y0 <= py) != (y1 <= py))
                for a, b in zip(xs[::2], xs[1::2]):
                    a, b = max(a, 0.0), min(b, float(w))
                    if b <= a:
                        continue
                    touched = True
                    i, j = int(a), int(b)
                    if i == j:
                        row[i] += (b - a) / SUB
                    else:
                        row[i] += (i + 1 - a) / SUB
                        for x in range(i + 1, j):
                            row[x] += 1.0 / SUB
                        if j < w:
                            row[j] += (b - j) / SUB
            if touched:
                base = y * w
                for x in range(w):
                    if row[x] > out[base + x]:
                        out[base + x] = min(row[x], 1.0)
    return out


def tear(points, rough, rng, step=9.0):
    """Breaks straight edges into the ragged line of torn paper."""
    out = []
    for (x0, y0), (x1, y1) in zip(points, points[1:] + points[:1]):
        length = math.hypot(x1 - x0, y1 - y0)
        if length < 1e-6:
            continue
        n = max(1, int(length / step))
        nx, ny = -(y1 - y0) / length, (x1 - x0) / length
        drift = 0.0
        for i in range(n):
            t = i / n
            drift = drift * 0.6 + rng.uniform(-rough, rough) * 0.7
            d = drift if i else 0.0
            out.append((x0 + (x1 - x0) * t + nx * d, y0 + (y1 - y0) * t + ny * d))
    return out


def dilate(m, w, h, r):
    wide = [0.0] * (w * h)
    for y in range(h):
        row = m[y * w:(y + 1) * w]
        if any(row):
            wide[y * w:(y + 1) * w] = [max(row[max(0, x - r):x + r + 1]) for x in range(w)]
    out = [0.0] * (w * h)
    for x in range(w):
        column = wide[x::w]
        if any(column):
            out[x::w] = [max(column[max(0, y - r):y + r + 1]) for y in range(h)]
    return out


def value_noise(w, h, cell, rng):
    gw, gh = w // cell + 2, h // cell + 2
    grid = [rng.random() for _ in range(gw * gh)]
    out = [0.0] * (w * h)
    for y in range(h):
        gy, fy = divmod(y, cell)
        fy /= cell
        top = grid[gy * gw:(gy + 1) * gw]
        bottom = grid[(gy + 1) * gw:(gy + 2) * gw]
        line = [a + (b - a) * fy for a, b in zip(top, bottom)]
        for x in range(w):
            gx = x // cell
            out[y * w + x] = line[gx] + (line[gx + 1] - line[gx]) * ((x % cell) / cell)
    return out


class Canvas:
    def __init__(self, w, h, seed):
        self.w, self.h = w, h
        self.rng = random.Random(seed)
        n = w * h
        self.r, self.g, self.b, self.a = [0.0] * n, [0.0] * n, [0.0] * n, [0.0] * n
        self.fibre = value_noise(w, h, 3, self.rng)
        self.blotch = value_noise(w, h, 46, self.rng)

    def blend(self, i, color, a):
        under = self.a[i] * (1 - a)
        total = a + under
        if total <= 0:
            return
        self.r[i] = (color[0] * a + self.r[i] * under) / total
        self.g[i] = (color[1] * a + self.g[i] * under) / total
        self.b[i] = (color[2] * a + self.b[i] * under) / total
        self.a[i] = total

    def paint(self, m, color, alpha=1.0, texture=1.0, dots=None, dot_color=None, gradient=None):
        """dots: (cell, size at top, size at bottom); gradient: a second colour at the bottom."""
        w = self.w
        cos, sin = math.cos(0.42), math.sin(0.42)
        for i, cover in enumerate(m):
            if cover <= 0:
                continue
            x, y = i % w, i // w
            t = y / self.h
            c = color
            if gradient:
                c = [color[k] + (gradient[k] - color[k]) * t for k in range(3)]
            k = 1.0 + texture * ((self.fibre[i] - 0.5) * 0.16 + (self.blotch[i] - 0.5) * 0.26)
            c = (min(255, c[0] * k), min(255, c[1] * k), min(255, c[2] * k))
            if dots:
                cell, top, bottom = dots
                u, v = (x * cos + y * sin) % cell - cell / 2, (y * cos - x * sin) % cell - cell / 2
                radius = cell * (top + (bottom - top) * t)
                edge = radius - math.hypot(u, v) + 0.5
                if edge > 0:
                    e = min(edge, 1.0)
                    c = tuple(c[j] + (dot_color[j] - c[j]) * e for j in range(3))
            self.blend(i, c, cover * alpha)

    def shadow(self, m, dx=10, dy=14, strength=0.55):
        w, h, q = self.w, self.h, 4
        sw, sh = w // q + 1, h // q + 1
        small = [0.0] * (sw * sh)
        for y in range(0, h, q):
            small[(y // q) * sw:(y // q) * sw + len(range(0, w, q))] = m[y * w:(y + 1) * w:q]
        for _ in range(2):
            small = [sum(small[y * sw + max(0, x - 2):y * sw + min(sw, x + 3)]) / 5
                     for y in range(sh) for x in range(sw)]
            columns = [small[x::sw] for x in range(sw)]
            for x, column in enumerate(columns):
                small[x::sw] = [sum(column[max(0, y - 2):y + 3]) / 5 for y in range(sh)]
        for y in range(h):
            sy = (y - dy) / q
            if sy < 0 or sy >= sh - 1:
                continue
            for x in range(w):
                sx = (x - dx) / q
                if sx < 0 or sx >= sw - 1:
                    continue
                ix, iy = int(sx), int(sy)
                fx, fy = sx - ix, sy - iy
                a = small[iy * sw + ix] * (1 - fx) + small[iy * sw + ix + 1] * fx
                b = small[(iy + 1) * sw + ix] * (1 - fx) + small[(iy + 1) * sw + ix + 1] * fx
                v = a * (1 - fy) + b * fy
                if v > 0.004:
                    self.blend(y * w + x, (0, 0, 0), v * strength)

    def cut(self, polygons, color, edge=BONE, border=4, rough=2.5, shadow=True, **paint):
        """A piece of torn paper: its shadow, the pale torn rim and the printed face."""
        core = mask(self.w, self.h, [tear(p, rough, self.rng) for p in polygons])
        if border:
            rim = dilate(core, self.w, self.h, border)
            noise = value_noise(self.w, self.h, 5, self.rng)
            rim = [v if c > 0.5 else v * max(0.0, min(1.0, noise[i] * 3.0 - 0.7))
                   for i, (v, c) in enumerate(zip(rim, core))]
        else:
            rim = core
        if shadow:
            self.shadow(rim)
        if border:
            self.paint(rim, edge, texture=0.6)
        self.paint(core, color, **paint)

    def flat(self, polygons, color, alpha=1.0, rough=0.0, **paint):
        if rough:
            polygons = [tear(p, rough, self.rng) for p in polygons]
        self.paint(mask(self.w, self.h, polygons), color, alpha, **paint)

    def save(self, name):
        w, h = self.w, self.h
        raw = bytearray()
        for y in range(h):
            raw.append(0)
            for i in range(y * w, (y + 1) * w):
                a = int(self.a[i] * 255 + 0.5)
                if a:
                    raw += bytes((int(min(self.r[i], 255)), int(min(self.g[i], 255)), int(min(self.b[i], 255)), min(a, 255)))
                else:
                    raw += b"\0\0\0\0"

        def chunk(kind, data):
            return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

        with open(os.path.join(OUT, name + ".png"), "wb") as f:
            f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
                    + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))


# ------------------------------------------------------------------ shapes
def ellipse(cx, cy, rx, ry, n=48, start=0.0, end=2 * math.pi):
    return [(cx + rx * math.cos(start + (end - start) * i / n), cy + ry * math.sin(start + (end - start) * i / n))
            for i in range(n)]


def rect(x0, y0, x1, y1):
    return [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]


def line(x0, y0, x1, y1, width):
    length = math.hypot(x1 - x0, y1 - y0) or 1
    nx, ny = -(y1 - y0) / length * width / 2, (x1 - x0) / length * width / 2
    return [(x0 + nx, y0 + ny), (x1 + nx, y1 + ny), (x1 - nx, y1 - ny), (x0 - nx, y0 - ny)]


def mirror(half, cx):
    """A symmetric outline from its right half, listed top to bottom as offsets from cx."""
    return [(cx + x, y) for x, y in half] + [(cx - x, y) for x, y in reversed(half)]


def eyes(c, cx, cy, gap, size, color):
    for side in (-1, 1):
        x = cx + side * gap
        c.flat([ellipse(x, cy, size * 2.6, size * 1.5)], color, alpha=0.22, texture=0)
        c.flat([[(x - side * size * 1.5, cy + size * 0.45), (x + side * size * 1.4, cy - size * 0.75),
                 (x + side * size * 0.6, cy + size * 0.55)]], color, texture=0)


# ------------------------------------------------------------------ pieces
def backdrop(name, color, low, dot):
    c = Canvas(1800, 1040, name)
    c.paint([1.0] * (c.w * c.h), color, gradient=low, dots=(14, 0.04, 0.42), dot_color=dot, texture=1.3)
    c.save(name)


def moon():
    c = Canvas(420, 420, "moon")
    c.cut([ellipse(210, 205, 170, 170)], (255, 190, 90), gradient=(150, 60, 50), dots=(10, 0.05, 0.6), dot_color=WINE)
    for x, y, r in ((150, 150, 34), (265, 230, 46), (180, 285, 24)):
        c.flat([ellipse(x, y, r, r * 0.85)], (150, 70, 50), alpha=0.4, rough=3)
    c.save("moon")


def sea(name, color, edge, seed):
    c = Canvas(1800, 260, seed)
    rng = c.rng
    top, x = [], 0
    while x < 1800:
        top += [(x, 74 + rng.uniform(-8, 8)), (x + 60, 40 + rng.uniform(-10, 10))]
        x += rng.randint(110, 190)
    c.cut([top + [(1800, 70), (1800, 270), (0, 270)]], color, edge=edge, border=3, dots=(9, 0.0, 0.33), dot_color=INK)
    c.save(name)


def island():
    c = Canvas(900, 520, "island")
    rock = [(30, 500), (120, 420), (170, 340), (260, 330), (300, 270), (420, 280), (470, 240), (560, 290),
            (660, 300), (720, 380), (830, 430), (880, 500)]
    tower = [(408, 290), (415, 130), (395, 128), (450, 30), (505, 128), (486, 130), (493, 290)]
    c.cut([rock, tower, rect(270, 250, 400, 320), [(262, 252), (335, 190), (408, 252)],
           rect(520, 262, 640, 330), [(512, 264), (580, 215), (648, 264)]], (19, 14, 24), edge=SAND, border=3,
          dots=(9, 0.0, 0.25), dot_color=PLUM)
    for x, y in ((438, 150), (438, 205), (462, 205), (312, 282), (356, 282), (570, 292)):
        c.flat([ellipse(x + 6, y + 10, 18, 22)], AMBER, alpha=0.2, texture=0)
        c.flat([ellipse(x + 6, y, 6, 6, 12, math.pi, 2 * math.pi) + [(x + 12, y + 18), (x, y + 18)]], AMBER, texture=0)
    c.save("island")


def diamond():
    c = Canvas(520, 620, "diamond")
    crown = [(160, 80), (360, 80), (480, 230), (40, 230)]
    c.cut([[(160, 80), (360, 80), (480, 230), (260, 570), (40, 230)]], ICE, gradient=(84, 92, 160), border=6,
          rough=1.6, dots=(11, 0.0, 0.34), dot_color=(60, 50, 110))
    faces = [([(160, 80), (260, 80), (190, 230)], (238, 246, 255)), ([(360, 80), (480, 230), (330, 230)], (120, 140, 200)),
             ([(190, 230), (260, 80), (330, 230)], (196, 226, 245)), ([(40, 230), (190, 230), (260, 570)], (150, 190, 225)),
             ([(330, 230), (480, 230), (260, 570)], (70, 74, 140)), ([(190, 230), (330, 230), (260, 570)], (112, 120, 186))]
    for face, color in faces:
        c.flat([face], color, alpha=0.82, dots=(8, 0.0, 0.2), dot_color=(50, 40, 90))
    for a, b in ((crown[0], (190, 230)), ((260, 80), (190, 230)), ((260, 80), (330, 230)), (crown[1], (330, 230))):
        c.flat([line(a[0], a[1], b[0], b[1], 3)], BONE, alpha=0.8, texture=0)
    c.flat([line(40, 230, 480, 230, 4)], BONE, alpha=0.9, texture=0)
    c.flat([[(215, 130), (222, 165), (250, 172), (222, 180), (215, 215), (208, 180), (180, 172), (208, 165)]],
           (255, 255, 255), texture=0)
    c.save("diamond")


def rays(name, color, count, alpha):
    c = Canvas(900, 900, name)
    polygons = []
    for i in range(count):
        a = 2 * math.pi * i / count + c.rng.uniform(-0.05, 0.05)
        half = c.rng.uniform(0.035, 0.085)
        r = c.rng.uniform(330, 446)
        polygons.append([(450 + 90 * math.cos(a), 450 + 90 * math.sin(a)),
                         (450 + r * math.cos(a - half), 450 + r * math.sin(a - half)),
                         (450 + r * math.cos(a + half), 450 + r * math.sin(a + half))])
    c.flat(polygons, color, alpha=alpha, rough=2.0, dots=(12, 0.3, 0.3), dot_color=WINE)
    c.save(name)


def spiral():
    c = Canvas(900, 900, "spiral")
    c.cut([ellipse(450, 450, 420, 420, 80)], (38, 12, 30), edge=ROSE, border=5)
    for arm in range(3):
        outer, inner = [], []
        for i in range(161):
            t = i / 160
            a = arm * 2 * math.pi / 3 + t * 4.6 * math.pi
            r, width = 14 + 396 * t, 8 + 48 * t
            outer.append((450 + min(418, r + width / 2) * math.cos(a), 450 + min(418, r + width / 2) * math.sin(a)))
            inner.append((450 + max(0, r - width / 2) * math.cos(a), 450 + max(0, r - width / 2) * math.sin(a)))
        c.flat([outer + inner[::-1]], (214, 52, 92), gradient=(160, 30, 80), dots=(9, 0.05, 0.3), dot_color=INK)
    c.save("spiral")


def balthazar():
    c = Canvas(720, 760, "balthazar")
    robe = mirror([(0, 150), (46, 165), (70, 200), (150, 120), (135, 270), (205, 330), (330, 300), (345, 345),
                   (250, 420), (190, 410), (225, 600), (300, 750)], 360)
    head = mirror([(0, 80), (44, 95), (58, 150), (46, 210), (18, 248), (0, 256)], 360)
    c.cut([robe], (38, 14, 30), edge=SAND, gradient=INK, dots=(12, 0.34, 0.0), dot_color=WINE)
    c.cut([mirror([(0, 270), (26, 280), (60, 750), (0, 750)], 360)], WINE, border=2, shadow=False,
          dots=(10, 0.0, 0.3), dot_color=INK)
    c.cut([head], (168, 150, 140), border=3, gradient=(90, 70, 78), dots=(7, 0.0, 0.36), dot_color=INK)
    c.cut([mirror([(0, 66), (52, 78), (76, 140), (50, 122), (26, 112), (0, 134)], 360)], INK, border=2, shadow=False)
    c.flat([line(312, 148, 346, 164, 9), line(408, 148, 374, 164, 9), [(360, 160), (372, 205), (350, 205)]], INK)
    eyes(c, 360, 176, 28, 11, AMBER)
    c.flat([mirror([(0, 224), (24, 219), (30, 230), (0, 232)], 360)], INK)
    for side in (-1, 1):
        hx = 360 + side * 322
        for k in range(4):
            a = -math.pi / 2 + side * (0.75 - k * 0.42)
            c.flat([[(hx - 14, 318), (hx + 14, 318), (hx + 78 * math.cos(a), 318 + 92 * math.sin(a))]],
                   (176, 156, 146), rough=1.0)
        c.flat([ellipse(hx, 322, 24, 20)], (176, 156, 146))
    c.save("balthazar")


def vampire(name, seed, eye, rim, asleep=False, hat=False):
    c = Canvas(420, 660, seed)
    cloak = mirror([(0, 40), (58, 66), (86, 130), (74, 200), (120, 240), (148, 330), (140, 420), (190, 640),
                    (112, 610), (70, 648), (28, 604), (0, 640)], 210)
    c.cut([cloak], (31, 23, 40), edge=rim, gradient=(9, 7, 12), dots=(10, 0.3, 0.0), dot_color=PLUM)
    c.cut([mirror([(0, 90), (44, 108), (50, 165), (30, 215), (0, 236)], 210)], (8, 6, 10), border=0, shadow=False)
    c.cut([mirror([(0, 148), (30, 150), (24, 196), (0, 222)], 210)], (196, 180, 170), border=0, shadow=False,
          gradient=(100, 80, 90), dots=(6, 0.0, 0.32), dot_color=INK)
    if asleep:
        c.flat([line(186, 164, 204, 168, 4), line(234, 164, 216, 168, 4)], INK)
    else:
        eyes(c, 210, 164, 17, 8, eye)
    c.flat([mirror([(0, 196), (13, 194), (0, 200)], 210), [(199, 196), (205, 196), (202, 210)],
            [(215, 196), (221, 196), (218, 210)]], BONE, texture=0)
    c.flat([line(150, 250, 210, 330, 5), line(270, 250, 210, 330, 5)], rim, alpha=0.7, rough=0.8)
    c.save(name)


def hands():
    """The strings of a puppeteer: a paper hand above and threads falling from it."""
    c = Canvas(900, 420, "strings")
    for i in range(11):
        x = 90 + i * 72 + c.rng.uniform(-20, 20)
        c.flat([line(450 + (i - 5) * 13, 66, x, 410, 2.4)], BONE, alpha=0.6, texture=0)
        c.flat([ellipse(x, 410, 6, 6, 10)], ROSE, texture=0)
    hand = [(380, -10), (520, -10), (526, 46), (556, 92), (540, 100), (500, 62), (496, 112), (478, 112),
            (470, 66), (458, 124), (440, 124), (434, 66), (418, 112), (400, 108), (404, 62), (366, 92),
            (352, 80), (384, 40)]
    c.cut([hand], (140, 118, 120), border=4, gradient=PLUM, dots=(8, 0.05, 0.3), dot_color=INK)
    c.save("strings")


def fledgling():
    c = Canvas(560, 640, "fledgling")
    body = [(250, 120), (318, 100), (368, 148), (366, 214), (330, 240), (420, 300), (520, 292), (524, 326),
            (424, 352), (360, 340), (362, 430), (460, 540), (496, 630), (420, 634), (382, 558), (306, 500),
            (254, 560), (170, 634), (70, 638), (176, 528), (214, 420), (130, 470), (36, 560), (96, 400),
            (190, 300), (236, 246)]
    c.cut([body], (36, 27, 46), edge=AMBER, gradient=(10, 8, 14), dots=(10, 0.26, 0.0), dot_color=PLUM)
    c.cut([[(286, 140), (342, 148), (350, 204), (318, 224), (292, 196)]], (12, 9, 14), border=0, shadow=False)
    c.flat([[(302, 174), (322, 170), (316, 182)], [(334, 172), (348, 174), (340, 184)]], ROSE, texture=0)
    c.cut([[(506, 296), (556, 214), (548, 306), (520, 322)]], (214, 222, 232), border=2, rough=0.6)
    c.save("fledgling")


def shadow_wizard():
    """What the fledgling casts: a wizard."""
    c = Canvas(620, 820, "shadow_wizard")
    body = [(300, 820), (240, 640), (170, 470), (188, 330), (250, 270), (228, 236), (150, 228), (262, 186),
            (300, 20), (372, 60), (340, 68), (396, 188), (486, 232), (392, 238), (372, 272), (430, 330),
            (476, 420), (560, 300), (582, 310), (500, 470), (426, 470), (390, 640), (336, 820)]
    staff = line(566, 110, 520, 640, 14)
    c.cut([body, staff, ellipse(567, 100, 30, 30, 20)], (5, 4, 7), edge=ROSE, border=3, texture=0.5,
          dots=(11, 0.0, 0.22), dot_color=PLUM)
    c.save("shadow_wizard")


def ysolde():
    c = Canvas(520, 700, "ysolde")
    body = [(236, 120), (290, 108), (330, 150), (320, 214), (296, 236), (372, 300), (430, 420), (400, 440),
            (350, 380), (372, 470), (452, 680), (90, 680), (168, 474), (182, 330), (240, 240), (218, 190)]
    hat = [(150, 150), (228, 118), (268, 14), (324, 44), (290, 48), (310, 116), (384, 140), (262, 146)]
    staff = line(424, 130, 388, 670, 14)
    c.cut([staff], SAND, border=2, rough=0.8)
    c.flat([ellipse(426, 108, 70, 70)], AMBER, alpha=0.18, texture=0)
    c.cut([ellipse(426, 108, 32, 32)], AMBER, border=3, gradient=(255, 232, 170))
    c.cut([body], (156, 82, 34), edge=BONE, gradient=(52, 22, 34), dots=(11, 0.0, 0.4), dot_color=INK)
    c.cut([[(248, 150), (304, 152), (300, 210), (272, 232), (250, 204)]], (224, 196, 170), border=0, shadow=False,
          dots=(6, 0.0, 0.25), dot_color=WINE)
    c.flat([line(258, 172, 274, 176, 4), line(298, 172, 284, 176, 4), line(264, 208, 290, 208, 3)], INK)
    c.cut([hat], (84, 34, 40), border=4, dots=(9, 0.28, 0.0), dot_color=INK)
    c.save("ysolde")


def tower():
    c = Canvas(520, 820, "tower")
    shaft = [(170, 820), (188, 250), (150, 244), (150, 206), (188, 212), (190, 196), (262, 20), (334, 196),
             (336, 212), (374, 206), (374, 244), (336, 250), (356, 820)]
    c.cut([shaft], (24, 17, 30), edge=SAND, gradient=INK, dots=(10, 0.18, 0.0), dot_color=PLUM)
    for y in range(300, 800, 44):
        for x in range(200, 330, 52):
            if c.rng.random() < 0.55:
                c.flat([rect(x + (y // 44 % 2) * 20, y, x + 30 + (y // 44 % 2) * 20, y + 4)], STEEL, alpha=0.5, rough=1)
    c.flat([ellipse(262, 320, 92, 100)], AMBER, alpha=0.16, texture=0)
    c.cut([ellipse(262, 300, 40, 40, 20, math.pi, 2 * math.pi) + [(302, 372), (222, 372)]], AMBER,
          edge=(255, 224, 150), border=3, shadow=False)
    c.flat([line(262, 260, 262, 372, 6), line(222, 320, 302, 320, 6)], INK)
    c.save("tower")


def lamp():
    c = Canvas(640, 760, "lamp")
    c.flat([[(322, 112), (80, 740), (600, 740), (372, 112)]], AMBER, alpha=0.3, dots=(12, 0.0, 0.3),
           dot_color=(255, 224, 150), rough=3)
    c.flat([[(330, 112), (210, 700), (470, 700), (364, 112)]], (255, 226, 160), alpha=0.22, rough=3)
    c.cut([line(346, -10, 346, 50, 9), [(300, 50), (392, 50), (410, 76), (282, 76)]], (60, 44, 36), edge=SAND, border=3)
    c.cut([[(306, 76), (386, 76), (372, 130), (320, 130)]], (255, 232, 170), edge=AMBER, border=4)
    c.save("lamp")


def scrap(name, color, ink, seed):
    """A torn scrap of an old broadsheet: the praise, forgotten."""
    c = Canvas(280, 190, seed)
    c.cut([[(30, 26), (252, 40), (236, 160), (24, 148)]], color, edge=BONE, border=2, rough=4, dots=(8, 0.0, 0.2),
          dot_color=STEEL)
    c.flat([rect(48, 46, 190, 60)], ink, rough=1)
    for k in range(6):
        c.flat([rect(48, 76 + k * 12, 126 + c.rng.uniform(-10, 8), 81 + k * 12)], ink, alpha=0.6, rough=0.6)
    c.flat([ellipse(188, 110, 34, 34, 24)], ink, alpha=0.8, rough=2, dots=(6, 0.3, 0.1), dot_color=color)
    c.save(name)


def shard(name, color, points, seed):
    c = Canvas(220, 220, seed)
    c.cut([points], color, border=4, rough=3, dots=(9, 0.0, 0.34), dot_color=INK)
    c.save(name)


def strip(name, color, edge, seed, w=1240, h=108):
    c = Canvas(w, h, seed)
    rng = c.rng
    c.cut([[(22, 16 + rng.uniform(-5, 5)), (w * 0.5, 13), (w - 30, 18), (w - 16, h - 28), (w * 0.55, h - 20),
            (30, h - 24)]], color, edge=edge, border=3, rough=4.5, texture=0.5)
    c.save(name)


def wipe():
    c = Canvas(1100, 560, "wipe")
    c.cut([[(120, -30), (980, -30), (1060, 140), (990, 320), (1070, 590), (40, 590), (110, 380), (30, 180)]], INK,
          edge=BONE, border=4, rough=9, texture=0.9, dots=(9, 0.0, 0.18), dot_color=PLUM)
    c.save("wipe")


def grain():
    c = Canvas(880, 500, "grain")
    rng = c.rng
    for i in range(c.w * c.h):
        v = rng.random()
        if v > 0.86:
            c.r[i] = c.g[i] = c.b[i] = 235.0
            c.a[i] = (v - 0.86) * 0.9
        elif v < 0.2:
            c.a[i] = (0.2 - v) * 1.5
    c.save("grain")


def draw():
    backdrop("bg_night", NIGHT, (58, 24, 46), (9, 7, 14))
    backdrop("bg_wine", (16, 8, 14), (74, 18, 38), (6, 4, 8))
    backdrop("bg_ember", (20, 13, 14), (78, 40, 24), (10, 7, 8))
    moon()
    sea("sea_far", (38, 34, 60), STEEL, "far")
    sea("sea_mid", SEA, STEEL, "mid")
    sea("sea_near", (10, 10, 18), PLUM, "near")
    island()
    diamond()
    rays("rays_amber", AMBER, 22, 0.55)
    rays("rays_ice", ICE, 18, 0.6)
    spiral()
    balthazar()
    vampire("vamp_a", "a", ROSE, ROSE)
    vampire("vamp_b", "b", ROSE, SAND)
    vampire("vamp_c", "c", AMBER, STEEL)
    vampire("vamp_asleep", "d", ROSE, STEEL, asleep=True)
    hands()
    fledgling()
    shadow_wizard()
    ysolde()
    tower()
    lamp()
    scrap("scrap_a", (200, 188, 160), INK, "s1")
    scrap("scrap_b", (158, 140, 120), INK, "s2")
    shard("shard_rose", ROSE, [(30, 40), (190, 20), (120, 200)], "r")
    shard("shard_amber", AMBER, [(20, 120), (150, 24), (200, 150), (110, 190)], "am")
    shard("shard_bone", BONE, [(50, 30), (170, 70), (140, 196), (30, 150)], "bo")
    strip("strip_bone", BONE, (255, 248, 232), "l1")
    strip("strip_ink", (20, 14, 20), ROSE, "l2")
    strip("strip_rose", (176, 30, 62), BONE, "title", 900, 260)
    wipe()
    grain()


# ------------------------------------------------------------------ layout
# (id, image, centre x, centre y, width, height, options) on a 1600x900 stage, back to front.
# depth: how far the piece follows the camera. sway: (pixels, seconds, degrees) of idle drift.
def P(name, image, x, y, w, h, depth=0.5, sway=(0, 6, 0), r=0, o=1.0):
    return dict(id=name, image=image, x=x, y=y, w=w, h=h, depth=depth, sway=sway, r=r, o=o)


def bg(scene, image):
    return P(scene + "_bg", image, 800, 450, 1800, 1040, depth=0.08)


SCENES = {
    "s1": [bg("s1", "bg_night"), P("s1_moon", "moon", 1150, 220, 360, 360, 0.15, (5, 9, 1)),
           P("s1_sea_far", "sea_far", 800, 560, 1900, 260, 0.3, (14, 7, 0)),
           P("s1_island", "island", 690, 390, 900, 520, 0.5, (0, 6, 0)),
           P("s1_sea_mid", "sea_mid", 800, 690, 1900, 280, 0.8, (26, 6, 0)),
           P("s1_sea_near", "sea_near", 800, 860, 2000, 320, 1.3, (38, 5, 0))],
    "s2": [bg("s2", "bg_night"), P("s2_rays", "rays_ice", 800, 330, 1100, 1100, 0.2),
           P("s2_shard1", "shard_bone", 450, 200, 130, 130, 0.9, (14, 5, 9)),
           P("s2_shard2", "shard_rose", 1150, 250, 150, 150, 1.2, (18, 6, 12)),
           P("s2_shard3", "shard_amber", 1070, 500, 100, 100, 0.7, (12, 4, 10)),
           P("s2_diamond", "diamond", 800, 330, 430, 512, 0.5, (10, 5, 1.5)),
           P("s2_shard4", "shard_bone", 520, 500, 90, 90, 1.4, (16, 5, 14))],
    "s3": [bg("s3", "bg_wine"), P("s3_rays", "rays_amber", 800, 300, 1000, 1000, 0.15, o=0.55),
           P("s3_scrap1", "scrap_a", 280, 190, 290, 197, 0.4, (16, 7, 6), r=-12),
           P("s3_scrap2", "scrap_b", 1330, 170, 260, 176, 0.3, (14, 6, 7), r=10),
           P("s3_bal", "balthazar", 800, 390, 720, 760, 0.6, (6, 6, 0.6)),
           P("s3_scrap3", "scrap_b", 300, 500, 240, 163, 1.1, (20, 5, 9), r=14),
           P("s3_scrap4", "scrap_a", 1310, 450, 310, 210, 1.3, (22, 6, 8), r=-9)],
    "s4": [bg("s4", "bg_wine"), P("s4_spiral", "spiral", 800, 340, 880, 880, 0.2),
           P("s4_strings", "strings", 800, 190, 900, 420, 0.9, (22, 4.5, 2)),
           P("s4_bal", "balthazar", 800, 440, 520, 549, 0.5, (5, 5, 0.6)),
           P("s4_sleep1", "vamp_asleep", 330, 530, 300, 471, 0.9, (10, 4, 2.5)),
           P("s4_sleep2", "vamp_asleep", 1270, 530, 300, 471, 0.9, (10, 4.6, 2.5))],
    "s5": [bg("s5", "bg_wine"), P("s5_moon", "moon", 800, 250, 500, 500, 0.15, o=0.8),
           P("s5_v1", "vamp_c", 260, 420, 300, 471, 0.4, (6, 5, 1)),
           P("s5_v2", "vamp_b", 1340, 420, 300, 471, 0.4, (6, 5.5, 1)),
           P("s5_v3", "vamp_b", 520, 430, 360, 566, 0.7, (8, 4.5, 1)),
           P("s5_v4", "vamp_c", 1085, 430, 360, 566, 0.7, (8, 4.8, 1)),
           P("s5_v5", "vamp_a", 800, 430, 460, 723, 1.0, (7, 5, 0.6)),
           P("s5_strings", "strings", 800, 60, 1200, 420, 0.5, (30, 6, 1.5), o=0.5)],
    "s6": [bg("s6", "bg_night"), P("s6_shard1", "shard_bone", 250, 180, 110, 110, 0.3, (10, 6, 8), o=0.5),
           P("s6_slash", "shard_rose", 420, 330, 620, 620, 0.3, (8, 7, 2), r=20, o=0.75),
           P("s6_lamp", "lamp", 1180, 330, 640, 760, 0.6, (5, 4, 1.6)),
           P("s6_hero", "fledgling", 560, 370, 560, 640, 0.9, (5, 4.5, 0.5))],
    "s7": [bg("s7", "bg_ember"), P("s7_moon", "moon", 330, 190, 250, 250, 0.1, (4, 8, 1)),
           P("s7_sea_far", "sea_far", 800, 600, 1900, 260, 0.3, (16, 7, 0)),
           P("s7_tower", "tower", 1120, 310, 480, 757, 0.45),
           P("s7_ysolde", "ysolde", 1360, 410, 360, 485, 0.75, (6, 5.5, 0.8)),
           P("s7_sea_mid", "sea_mid", 800, 700, 1900, 280, 0.8, (26, 6, 0)),
           P("s7_hero", "fledgling", 350, 500, 330, 377, 1.1, (7, 3.5, 1.2)),
           P("s7_sea_near", "sea_near", 800, 880, 2000, 320, 1.3, (38, 5, 0))],
    "s8": [bg("s8", "bg_ember"), P("s8_lamp", "lamp", 420, 330, 640, 760, 0.3, (4, 4, 1.4)),
           P("s8_shadow", "shadow_wizard", 800, 335, 540, 714, 0.9, (3, 6, 0.6), r=28),
           P("s8_hero", "fledgling", 620, 450, 380, 434, 0.9, (4, 4.5, 0.4))],
    "title": [bg("title", "bg_wine"), P("title_rays", "rays_amber", 800, 420, 1300, 1300, 0.1, o=0.5),
              P("title_v1", "vamp_c", 260, 520, 360, 566, 0.6, (6, 5, 1), o=0.85),
              P("title_v2", "vamp_b", 1340, 520, 360, 566, 0.6, (6, 5.5, 1), o=0.85),
              P("title_diamond", "diamond", 800, 190, 220, 262, 0.4, (8, 5, 2))],
}

RML_HEAD = """<rml>
<head>
    <!-- Generated by tools/gen_opening_art.py. The motion is in sequences/opening.seq.json -->
    <title>Opening</title>
    <script>
        rmlui:LoadFontFace("game/stealth/ui/fonts/Teko-SemiBold.ttf")
    </script>
    <style>
        body { font-family: Teko Light; color: #ece6da; width: 100%; height: 100%; }
        div { display: block; position: absolute; left: 0px; top: 0px; }
        img { display: block; position: absolute; left: 0px; top: 0px; }
        img.glyph { display: inline-block; position: static; vertical-align: middle; }
        #black { width: 100%; height: 100%; background-color: #070608; }
        #fade { width: 100%; height: 100%; background-color: #070608; }
        #stage { width: 1600px; height: 900px; }
        .scene { width: 1600px; height: 900px; display: none; }
        .strip { width: 1240px; height: 108px; }
        .strip div { width: 1240px; top: 17px; text-align: center; font-size: 62px; line-height: 68px; }
        #line1text { color: #140e12; }
        #line2text { color: #f4ecdc; }
        #titlecard { width: 900px; height: 260px; }
        #titlename { width: 900px; top: 26px; text-align: center; font-size: 190px; line-height: 190px;
            color: #f4ecdc; font-effect: shadow(7px 6px #0c0b0d); }
        .bar { background-color: #070608; }
        #hint { width: 100%; top: auto; bottom: 14px; text-align: right; font-size: 25px; color: #9d958d; }
        #hinttext { position: relative; padding-right: 30px; display: block; }
        #holdtrack { left: auto; right: 30px; top: -8px; width: 190px; height: 6px; background-color: #262226; }
        #holdfill { width: 0px; height: 6px; background-color: #ffb02e; }
    </style>
</head>
<body id="opening">
    <div id="black"></div>
    <div id="stage">
"""


def layout():
    out = [RML_HEAD]
    for scene, pieces in SCENES.items():
        out.append('        <div id="%s" class="scene">\n' % scene)
        for p in pieces:
            out.append('            <img id="%s" src="opening/%s.png" style="width: %dpx; height: %dpx; opacity: 0;" '
                       'pose="%g %g %g %g %g %g %g %g %g %g"/>\n'
                       % (p["id"], p["image"], p["w"], p["h"], p["x"], p["y"], p["w"], p["h"], p["r"], p["o"],
                          p["depth"], *p["sway"]))
        out.append("        </div>\n")
    out.append("""        <div id="titlecard" style="opacity: 0;" pose="800 540 900 260 -2 1 0.2 0 6 0">
            <img src="opening/strip_rose.png" style="width: 900px; height: 260px;"/>
            <div id="titlename">THE RAID</div>
        </div>
        <div id="line1" class="strip" style="opacity: 0;" pose="780 700 1240 108 -1.2 1 0 2 5 0.15">
            <img src="opening/strip_bone.png" style="width: 1240px; height: 108px;"/>
            <div id="line1text"></div>
        </div>
        <div id="line2" class="strip" style="opacity: 0;" pose="826 804 1240 108 0.9 1 0 2 5.6 0.15">
            <img src="opening/strip_ink.png" style="width: 1240px; height: 108px;"/>
            <div id="line2text"></div>
        </div>
        <img id="wipe" src="opening/wipe.png" style="width: 2200px; height: 1120px; opacity: 0;" pose="800 450 2200 1120 0 1 0 0 6 0"/>
    </div>
    <img id="grain" src="opening/grain.png"/>
    <img id="vignette" src="img/vignette.png" style="width: 100%; height: 100%; image-color: #000000b0;"/>
    <div id="bar_left" class="bar"></div>
    <div id="bar_right" class="bar"></div>
    <div id="bar_top" class="bar"></div>
    <div id="bar_bottom" class="bar"></div>
    <div id="fade"></div>
    <div id="hint">
        <div id="holdtrack"><div id="holdfill"></div></div>
        <span id="hinttext">Hold Esc or Enter to skip</span>
    </div>
</body>
</rml>
""")
    with open(os.path.join(UI, "opening.rml"), "w", newline="\n") as f:
        f.write("".join(out))


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    layout()
    draw()
