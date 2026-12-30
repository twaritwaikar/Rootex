"""Procedural, tiling collage textures: albedo, normal and specular maps for the levels.

Run from anywhere: python game/stealth/tools/gen_textures.py [name ...]
Writes game/stealth/textures/surfaces/<name>_{albedo,normal,spec}.png. Standard library only.

Every surface is built like the opening cinematic: torn pieces of printed paper laid over black card,
with drop shadows, pale torn rims, halftone, hatching, woodcut lines and iron.

Normal maps are in tangent space with +x along +u and +y along +v (down the image).
The specular map's rgb is the shine. On floors its alpha marks where water can stand: 1 in the grooves
between tiles and in cracks, falling off to 0 on their faces. The basic pixel shader decides how full they are.
"""
import math
import os
import random
import struct
import zlib

OUT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "textures", "surfaces"))
SIZE = 512

# The palette of the menu and the cinematic (ui/palette.lua, gen_opening_art.py), as fractions
INK = (0.055, 0.045, 0.058)
CARD = (0.11, 0.095, 0.115)
CHARCOAL = (0.24, 0.215, 0.25)
SLATE = (0.34, 0.31, 0.36)
PLUM = (0.30, 0.16, 0.27)
NIGHT = (0.17, 0.14, 0.25)
BONE = (0.91, 0.87, 0.78)
SAND = (0.79, 0.66, 0.48)
AMBER = (1.0, 0.69, 0.18)
ROSE = (1.0, 0.30, 0.43)
WINE = (0.44, 0.09, 0.19)
ICE = (0.62, 0.76, 0.88)
STEEL = (0.39, 0.35, 0.37)


def clamp(v, low=0.0, high=1.0):
    return low if v < low else high if v > high else v


def mix(a, b, t):
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t)


def png(path, width, height, channels, data):
    """data: bytearray of width * height * channels. Uses the Up filter, which suits these images."""
    stride = width * channels
    raw = bytearray()
    previous = bytes(stride)
    for y in range(height):
        row = data[y * stride:(y + 1) * stride]
        raw.append(2)
        raw += bytes((a - b) & 255 for a, b in zip(row, previous))
        previous = row

    def chunk(kind, payload):
        return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))

    kinds = {3: 2, 4: 6}
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, kinds[channels], 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))


def noise(seed, cells_x, cells_y=None):
    """Tiling value noise in [0, 1] as a SIZE x SIZE list."""
    cells_y = cells_y or cells_x
    rng = random.Random(seed)
    lattice = [[rng.random() for _ in range(cells_x)] for _ in range(cells_y)]

    def axis(cells):
        out = []
        for i in range(SIZE):
            p = i * cells / SIZE
            k = int(p)
            t = p - k
            out.append((k % cells, (k + 1) % cells, t * t * (3 - 2 * t)))
        return out

    xs, ys = axis(cells_x), axis(cells_y)
    out = []
    for y0, y1, ty in ys:
        row = [a + (b - a) * ty for a, b in zip(lattice[y0], lattice[y1])]
        out.extend(row[x0] + (row[x1] - row[x0]) * tx for x0, x1, tx in xs)
    return out


# ------------------------------------------------------------------ shapes, in pixels, wrapping
def torn(points, rough, rng, step=11.0):
    """Breaks straight edges into the ragged line of torn paper."""
    out = []
    for (x0, y0), (x1, y1) in zip(points, points[1:] + points[:1]):
        length = math.hypot(x1 - x0, y1 - y0)
        n = max(1, int(length / step))
        nx, ny = -(y1 - y0) / max(length, 1e-6), (x1 - x0) / max(length, 1e-6)
        drift = 0.0
        for i in range(n):
            t = i / n
            drift = drift * 0.55 + rng.uniform(-rough, rough)
            d = drift if i else 0.0
            out.append((x0 + (x1 - x0) * t + nx * d, y0 + (y1 - y0) * t + ny * d))
    return out


def grown(points, by):
    cx = sum(p[0] for p in points) / len(points)
    cy = sum(p[1] for p in points) / len(points)
    out = []
    for x, y in points:
        d = max(math.hypot(x - cx, y - cy), 1e-6)
        out.append((x + (x - cx) / d * by, y + (y - cy) / d * by))
    return out


def box(x, y, w, h):
    return [(x, y), (x + w, y), (x + w, y + h), (x, y + h)]


def oval(x, y, rx, ry, n=20, turn=0.0):
    c, s = math.cos(turn), math.sin(turn)
    out = []
    for i in range(n):
        a = math.tau * i / n
        u, v = math.cos(a) * rx, math.sin(a) * ry
        out.append((x + u * c - v * s, y + u * s + v * c))
    return out


def spans(points):
    """Pixel indices inside the polygon, wrapped to the tile."""
    ys = [p[1] for p in points]
    edges = list(zip(points, points[1:] + points[:1]))
    for y in range(int(math.floor(min(ys))), int(math.ceil(max(ys))) + 1):
        py = y + 0.5
        xs = sorted(x0 + (py - y0) / (y1 - y0) * (x1 - x0) for (x0, y0), (x1, y1) in edges if (y0 <= py) != (y1 <= py))
        row = (y % SIZE) * SIZE
        for a, b in zip(xs[::2], xs[1::2]):
            for x in range(int(math.ceil(a - 0.5)), int(math.ceil(b - 0.5))):
                yield row + x % SIZE, x, y


# ------------------------------------------------------------------ prints: (x, y, colour) -> colour
def halftone(ink, cell=9.0, low=0.0, high=0.45, axis=(0.0, 1 / 160.0), angle=0.42):
    """Dots of `ink` which grow along the axis (per pixel)."""
    c, s = math.cos(angle), math.sin(angle)

    def draw(x, y, base):
        u, v = (x * c + y * s) % cell - cell / 2, (y * c - x * s) % cell - cell / 2
        t = (x * axis[0] + y * axis[1]) % 1.0
        return ink if math.hypot(u, v) < cell * (low + (high - low) * t) else base
    return draw


def hatch(ink, gap=7, width=2, slope=1, where=None):
    def draw(x, y, base):
        if where and not where(x, y):
            return base
        return ink if (x + slope * y) % gap < width else base
    return draw


def newsprint(ink, seed):
    """Lines of unreadable type."""
    rng = random.Random(seed)
    words = [[rng.random() > 0.22 for _ in range(64)] for _ in range(64)]

    def draw(x, y, base):
        if y % 9 < 4 and words[(y // 9) % 64][(x // 8) % 64] and x % 8 < 7:
            return ink
        return base
    return draw


class Sheet:
    def __init__(self, seed, ground=INK, shine=0.05):
        n = SIZE * SIZE
        self.rng = random.Random(seed)
        self.color = [ground] * n
        self.height = [0.0] * n
        self.shine = [shine] * n
        self.mirror = [0.0] * n
        self.floor = False

    def crack(self, count, length=70.0):
        """Thin jagged breaks across tiles, which hold water like the grooves do."""
        rng = self.rng
        for _ in range(count):
            x, y, a = rng.uniform(0, SIZE), rng.uniform(0, SIZE), rng.uniform(0, math.tau)
            step = length / 6
            for i in range(6):
                a += rng.uniform(-0.8, 0.8)
                end = (x + math.cos(a) * step, y + math.sin(a) * step)
                self.line((x, y), end, 3.2 - 0.3 * i, INK, 0.0, 0.05)
                x, y = end

    def grooves(self, half):
        """The water mask at half size, from whatever lies lower than the tile faces."""
        low = [(x, y) for y in range(half) for x in range(half)
               if min(self.height[2 * y * SIZE + 2 * x], self.height[(2 * y + 1) * SIZE + 2 * x + 1]) < 0.5]
        near = [(dx, dy, 1.0 - math.hypot(dx, dy) / 5.0) for dy in range(-4, 5) for dx in range(-4, 5)
                if math.hypot(dx, dy) < 5.0]
        mask = [0.0] * (half * half)
        for x, y in low:
            for dx, dy, v in near:
                i = (y + dy) % half * half + (x + dx) % half
                if v > mask[i]:
                    mask[i] = v
        return mask

    def paint(self, points, color, height=None, shine=None, prints=(), alpha=1.0, mirror=None):
        for i, x, y in spans(points):
            c = color
            for p in prints:
                c = p(x, y, c)
            self.color[i] = c if alpha >= 1 else mix(self.color[i], c, alpha)
            if height is not None:
                self.height[i] = height
            if shine is not None:
                self.shine[i] = shine
            if mirror is not None:
                self.mirror[i] = mirror

    def shadow(self, points, dx=6, dy=9, strength=0.55):
        for i, _, _ in spans([(x + dx, y + dy) for x, y in points]):
            self.color[i] = mix(self.color[i], (0.0, 0.0, 0.0), strength)

    def cut(self, points, color, height=1.0, prints=(), rim=BONE, border=3.0, rough=2.2, shadow=True, shine=0.08):
        """A piece of torn paper: its shadow, the pale torn rim and the printed face."""
        face = torn(points, rough, self.rng)
        edge = torn(grown(points, border), rough * 1.5, self.rng, 7.0) if border else face
        if shadow:
            self.shadow(edge)
        if border:
            self.paint(edge, rim, height * 0.85, shine)
        self.paint(face, color, height, shine, prints)

    def line(self, a, b, width, color, height=None, shine=None, alpha=1.0):
        dx, dy = b[0] - a[0], b[1] - a[1]
        d = max(math.hypot(dx, dy), 1e-6)
        nx, ny = -dy / d * width / 2, dx / d * width / 2
        self.paint([(a[0] + nx, a[1] + ny), (b[0] + nx, b[1] + ny), (b[0] - nx, b[1] - ny), (a[0] - nx, a[1] - ny)],
                   color, height, shine, alpha=alpha)

    def rivet(self, x, y, r=7):
        self.shadow(oval(x, y, r, r, 12), 3, 4, 0.6)
        self.paint(oval(x, y, r, r, 14), STEEL, 2.4, 0.8)
        self.paint(oval(x - r * 0.25, y - r * 0.3, r * 0.4, r * 0.4, 8), BONE, 2.8, 1.0)

    def link(self, x, y, rx, ry, turn=0.0, thick=7):
        """One flat chain link: a ring of iron."""
        outer, inner = oval(x, y, rx, ry, 22, turn), oval(x, y, rx - thick, ry - thick, 22, turn)
        ring = outer + [outer[0], inner[0]] + inner[::-1]
        self.shadow(ring, 4, 6, 0.6)
        self.paint(ring, STEEL, 2.2, 0.7, (halftone(CHARCOAL, 5.0, 0.1, 0.45, (0.0, 1 / (2.0 * ry + 1))),))
        self.line(outer[13], outer[16], 2.0, BONE)

    def chain(self, y, count, rx=34, ry=17):
        step = SIZE / count
        for i in range(count):
            self.link(i * step + step / 2, y, rx, ry)
            self.line((i * step + step / 2 + rx * 0.62, y), ((i + 1) * step + step / 2 - rx * 0.62, y), 9, STEEL, 2.6, 0.7)
            self.line((i * step + step / 2 + rx * 0.62, y - 3), ((i + 1) * step + step / 2 - rx * 0.62, y - 3), 2, BONE)

    def save(self, name, strength=2.0, grain=0.10):
        fibre, blotch = noise(901, 170), noise(902, 11)
        height = self.height
        colors, normals = bytearray(), bytearray()
        for y in range(SIZE):
            up, down = ((y - 1) % SIZE) * SIZE, ((y + 1) % SIZE) * SIZE
            for x in range(SIZE):
                i = y * SIZE + x
                k = 1.0 + (fibre[i] - 0.5) * grain * 2.2 + (blotch[i] - 0.5) * 0.28
                r, g, b = self.color[i]
                colors += bytes((int(clamp(r * k) * 255), int(clamp(g * k) * 255), int(clamp(b * k) * 255)))
                nx = -(height[y * SIZE + (x + 1) % SIZE] - height[y * SIZE + (x - 1) % SIZE]) * strength \
                     - (fibre[y * SIZE + (x + 1) % SIZE] - fibre[i]) * 0.35
                ny = -(height[down + x] - height[up + x]) * strength - (fibre[down + x] - fibre[i]) * 0.35
                length = math.sqrt(nx * nx + ny * ny + 1)
                normals += bytes((int((nx / length * 0.5 + 0.5) * 255), int((ny / length * 0.5 + 0.5) * 255),
                                  int((1 / length * 0.5 + 0.5) * 255)))
        half = SIZE // 2
        shine = bytearray()
        water = self.grooves(half) if self.floor else None
        for y in range(half):
            for x in range(half):
                i = 2 * y * SIZE + 2 * x
                v = int(clamp(self.shine[i]) * 255)
                shine += bytes((v, v, v, int(clamp(water[y * half + x] if water else self.mirror[i]) * 255)))
        os.makedirs(OUT, exist_ok=True)
        png(os.path.join(OUT, name + "_albedo.png"), SIZE, SIZE, 3, colors)
        png(os.path.join(OUT, name + "_normal.png"), SIZE, SIZE, 3, normals)
        png(os.path.join(OUT, name + "_spec.png"), half, half, 4, shine)
        print("surface", name)


def slabs(sheet, cols, rows, colors, jitter=16, gap=5, prints=(), border=2.5, rim=None):
    """A grid of irregular torn pieces."""
    rng = sheet.rng
    w, h = SIZE / cols, SIZE / rows
    corners = [[(rng.uniform(-jitter, jitter), rng.uniform(-jitter, jitter)) for _ in range(cols)] for _ in range(rows)]

    def at(i, j):
        dx, dy = corners[j % rows][i % cols]
        return i * w + dx, j * h + dy

    for j in range(rows):
        for i in range(cols):
            quad = [at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)]
            quad = grown(quad, -gap)
            p = (rng.choice(prints)(quad),) if prints else ()
            sheet.cut(quad, rng.choice(colors), rng.uniform(0.9, 1.3), p, rim or mix(CHARCOAL, BONE, 0.35), border)


def flagstone(name):
    """The raid's courtyard: torn slabs of charcoal card, printed."""
    s = Sheet(3)
    prints = (
        lambda q: halftone(CARD, 10.0, 0.0, 0.45, (1 / 190.0, 1 / 230.0)),
        lambda q: halftone(SLATE, 8.0, 0.0, 0.3, (-1 / 170.0, 1 / 150.0)),
        lambda q: hatch(CARD, 9, 2, 1, lambda x, y: (x * 3 + y * 7) % 260 < 110),
        lambda q: (lambda x, y, c: c),
    )
    slabs(s, 4, 4, (CHARCOAL, CHARCOAL, mix(CHARCOAL, PLUM, 0.5), mix(CHARCOAL, SLATE, 0.6), mix(CHARCOAL, NIGHT, 0.5)),
          26, 4, prints)
    for _ in range(3):
        x, y = s.rng.uniform(0, SIZE), s.rng.uniform(0, SIZE)
        s.cut([(x, y), (x + 62, y + 8), (x + 54, y + 30), (x - 6, y + 24)], SAND, 1.6, (newsprint(CHARCOAL, 5),), BONE, 2)
    s.crack(10)
    s.floor = True
    s.save(name, 1.8)


def ashlar(name):
    """High walls: courses of torn paper blocks, inked like a woodcut, bound by one iron chain."""
    s = Sheet(17)
    rng = s.rng
    rows = 5
    h = SIZE / rows
    for row in range(rows):
        x = rng.uniform(0, 90)
        end = x + SIZE
        while x < end - 30:
            w = min(rng.uniform(110, 210), end - x)
            quad = [(x + 4, row * h + rng.uniform(2, 9)), (x + w - 4, row * h + rng.uniform(2, 9)),
                    (x + w - 6, row * h + h - rng.uniform(3, 8)), (x + 6, row * h + h - rng.uniform(3, 8))]
            base = rng.choice((CHARCOAL, CHARCOAL, mix(CHARCOAL, PLUM, 0.55), SLATE, mix(CHARCOAL, NIGHT, 0.6)))
            low = row * h + h * rng.uniform(0.55, 0.7)
            prints = [hatch(INK, 8, 3, rng.choice((1, -1)), lambda px, py, low=low: py > low + (px * 7 % 13)),
                      halftone(mix(base, BONE, 0.28), 9.0, 0.0, 0.3, (1 / 420.0, -1 / 140.0))]
            s.cut(quad, base, rng.uniform(1.0, 1.5), prints, mix(CHARCOAL, BONE, 0.42), 2.5)
            x += w
    s.chain(h * 2.0, 6, 34, 16)
    s.save(name, 2.0)


def rubble(name):
    """Ruins: a heap of ripped newsprint, black card and scorched scraps."""
    s = Sheet(29, CARD)
    rng = s.rng
    for n in range(150):
        x, y = (n % 12) * SIZE / 12 + rng.uniform(-25, 25), (n // 12) * SIZE / 12.5 + rng.uniform(-20, 20)
        w, h = rng.uniform(45, 110), rng.uniform(30, 70)
        t = rng.uniform(-0.6, 0.6)
        c, sn = math.cos(t), math.sin(t)
        quad = [(x + u * c - v * sn, y + u * sn + v * c) for u, v in
                ((-w / 2, -h / 2), (w / 2, -h / 2 + rng.uniform(-9, 9)), (w / 2 - rng.uniform(0, 20), h / 2), (-w / 2, h / 2))]
        kind = rng.random()
        if kind < 0.10:
            color, prints = mix(SAND, CHARCOAL, 0.45), [newsprint(CARD, n % 7)]
        elif kind < 0.16:
            color, prints = WINE, [halftone(INK, 8.0, 0.1, 0.45, (1 / 80.0, 1 / 90.0))]
        elif kind < 0.55:
            color, prints = CHARCOAL, [hatch(INK, 7, 2, rng.choice((1, -1)))]
        else:
            color, prints = rng.choice((CARD, CHARCOAL, mix(CHARCOAL, SLATE, 0.5))), \
                [halftone(SLATE, 9.0, 0.0, 0.28, (1 / 100.0, 1 / 120.0))]
        s.cut(quad, color, 0.6 + 1.2 * n / 150, prints, mix(CARD, BONE, 0.4), 2.0)
    s.save(name, 1.4)


def coping(name):
    """Tops and plinths: bands of black iron with rivets, and a torn edge of bone paper."""
    s = Sheet(41)
    for row in range(2):
        y = row * SIZE / 2
        for col in range(2):
            x = col * SIZE / 2 + row * 90
            s.cut(box(x + 5, y + 14, SIZE / 2 - 10, SIZE / 2 - 30), CHARCOAL, 1.4,
                  [halftone(CARD, 8.0, 0.05, 0.45, (0.0, 1 / 256.0)), hatch(SLATE, 23, 1, 2)], STEEL, 3, 1.0, shine=0.6)
            for px in (30, SIZE / 2 - 30):
                for py in (44, SIZE / 2 - 48):
                    s.rivet(x + px, y + py, 10)
        s.cut([(0, y - 6), (SIZE, y - 6), (SIZE, y + 7), (0, y + 7)], mix(BONE, SAND, 0.5), 1.9, border=0, rough=2.8)
    s.save(name, 2.0, 0.07)


def cracked(name):
    """Weak Island: scorched sheets torn apart, the rose of old fire showing through the rips."""
    s = Sheet(5, WINE)
    s.paint(box(0, 0, SIZE, SIZE), WINE, 0.0, 0.05, (halftone(ROSE, 11.0, 0.0, 0.34, (1 / 128.0, 1 / 171.0)),))
    prints = (
        lambda q: hatch(INK, 8, 2, 1, lambda x, y: (x + y * 2) % 300 < 150),
        lambda q: halftone(CARD, 9.0, 0.0, 0.46, (1 / 210.0, 1 / 160.0)),
        lambda q: halftone(SLATE, 7.0, 0.0, 0.25, (1 / 130.0, -1 / 200.0)),
    )
    slabs(s, 5, 5, (CARD, CHARCOAL, CHARCOAL, mix(CHARCOAL, WINE, 0.35)), 34, 3, prints, 2.0, mix(WINE, SAND, 0.45))
    s.crack(14)
    s.floor = True
    s.save(name, 2.2)


def planks(name):
    """The study's floor: black boards cut as a linocut, the grain carved out in sand."""
    s = Sheet(11)
    rng = s.rng
    count = 8
    h = SIZE / count
    wobble = noise(13, 6, 5)
    for row in range(count):
        base = rng.choice((CARD, mix(CARD, WINE, 0.35), CHARCOAL, mix(CARD, SAND, 0.16)))
        carve = mix(base, SAND, rng.uniform(0.28, 0.45))
        phase, knot = rng.uniform(0, 9), rng.uniform(0, SIZE)
        joint = rng.uniform(0, SIZE)

        def grain(x, y, c, row=row, carve=carve, phase=phase, knot=knot):
            v = y - row * h
            w = wobble[(y % SIZE) * SIZE + x % SIZE]
            d = math.hypot(((x - knot + SIZE / 2) % SIZE - SIZE / 2) / 2.6, v - h / 2)
            swirl = 26.0 * math.exp(-d * d / 500.0)
            ring = math.sin((v + swirl + w * 34 + 5 * math.sin(x * math.tau * 2 / SIZE + phase)) * 0.62)
            return carve if ring > 0.80 - 0.18 * math.sin(x * math.tau * 3 / SIZE + phase * 2) else c
        for part in range(2):
            x = joint + part * SIZE / 2
            s.cut(box(x + 2, row * h + 2, SIZE / 2 - 4, h - 4), base, rng.uniform(0.9, 1.15), [grain], CARD, 1.0, 0.8,
                  False, 0.3)
            for px in (x + 14, x + SIZE / 2 - 14):
                s.rivet(px, row * h + h / 2, 4)
    s.floor = True
    s.save(name, 1.5)


def marble(name):
    """The Diamond's floor: harlequin lozenges of black and wine paper with gilt seams."""
    s = Sheet(23, SAND, 0.6)
    half = SIZE / 8
    for j in range(8):
        for i in range(4):
            x, y = i * SIZE / 4 + (j % 2) * half, j * SIZE / 8
            quad = grown([(x, y - SIZE / 8), (x + half, y), (x, y + SIZE / 8), (x - half, y)], -4)
            if j % 2:
                base = WINE if (i + j // 2) % 2 else mix(WINE, PLUM, 0.6)
                prints = [halftone(mix(base, ROSE, 0.55), 10.0, 0.0, 0.36, (1 / 250.0, 1 / 180.0))]
            else:
                base = CARD if (i + j // 2) % 3 else NIGHT
                prints = [hatch(mix(base, SLATE, 0.6), 9, 1, 1 if i % 2 else -1)]
            s.paint(torn(quad, 1.4, s.rng), base, 1.0, 0.7, prints, mirror=0.75)
    for j in range(4):
        for i in range(2):
            x, y = i * SIZE / 2 + 0.0, j * SIZE / 4
            s.paint(oval(x, y, 9, 9, 4), BONE, 1.3, 1.0, mirror=0.3)
    s.crack(9)
    s.floor = True
    s.save(name, 1.6, 0.06)


def crystal(name):
    """The vault's walls: cut shards of dark paper, one edge of each catching ice or rose."""
    s = Sheet(43)
    rng = s.rng
    cols, rows = 4, 4
    w, h = SIZE / cols, SIZE / rows
    pts = [[(i * w + rng.uniform(-44, 44) + (j % 2) * w / 2, j * h + rng.uniform(-34, 34)) for i in range(cols)]
           for j in range(rows)]

    def at(i, j):
        x, y = pts[j % rows][i % cols]
        return x + (i // cols) * SIZE, y + (j // rows) * SIZE

    for j in range(rows):
        for i in range(cols):
            odd = j % 2
            tris = ([at(i, j), at(i + 1, j), at(i + odd, j + 1)],
                    [at(i + odd, j + 1), at(i + 1 + odd, j + 1), at(i + 1 - odd, j)])
            if odd:
                tris = ([at(i, j), at(i + 1, j), at(i + 1, j + 1)], [at(i, j), at(i + 1, j + 1), at(i, j + 1)])
            for k, tri in enumerate(tris):
                base = rng.choice((CARD, CARD, NIGHT, PLUM, CHARCOAL, mix(NIGHT, ICE, 0.18)))
                prints = [rng.choice((halftone(INK, 9.0, 0.0, 0.48, (1 / 140.0, 1 / 110.0)),
                                      hatch(mix(base, ICE, 0.22), 11, 1, rng.choice((1, -1))),
                                      (lambda x, y, c: c)))]
                face = grown(tri, -3)
                s.paint(torn(face, 0.8, rng), base, 0.8 + rng.random() * 0.9, 0.6, prints)
                s.line(face[0], face[1], 2.5, rng.choice((ICE, ICE, ROSE, SLATE)), 2.0, 0.9)
    s.save(name, 1.6, 0.06)


def books(name):
    """The study's walls: shelves of books cut from card, on iron brackets."""
    s = Sheet(31, CARD)
    rng = s.rng
    rows = 5
    step = SIZE / rows
    s.paint(box(0, 0, SIZE, SIZE), CARD, 0.0, 0.05, (hatch(INK, 6, 3, 1),))
    covers = (WINE, CHARCOAL, NIGHT, PLUM, SLATE, mix(AMBER, WINE, 0.45), mix(SAND, CHARCOAL, 0.3), INK)
    for row in range(rows):
        base = (row + 1) * step - 16
        x = rng.uniform(0, 30)
        end = x + SIZE
        while x < end - 18:
            w = min(rng.uniform(14, 36), end - x)
            if rng.random() < 0.08:
                x += w
                continue
            tall = rng.uniform(0.55, 0.92) * (step - 22)
            lean = rng.uniform(-7, 7) if rng.random() < 0.25 else 0.0
            color = rng.choice(covers)
            quad = [(x + 2 + lean, base - tall), (x + w - 1 + lean, base - tall), (x + w - 1, base), (x + 2, base)]
            s.cut(quad, color, 1.0 + rng.random() * 0.5,
                  [halftone(mix(color, INK, 0.55), 7.0, 0.0, 0.46, (1 / (w + 1), 0.0))], mix(CARD, BONE, 0.45), 1.5, 0.9)
            for band in (0.16, 0.8):
                y = base - tall + tall * band
                s.line((x + 4 + lean * (1 - band), y), (x + w - 3 + lean * (1 - band), y), 3, SAND if rng.random() < 0.7 else BONE)
            x += w
        s.cut(box(-8, base, SIZE + 16, 14), STEEL, 2.0, [halftone(CARD, 6.0, 0.1, 0.45, (0.0, 1 / 14.0))],
              mix(STEEL, BONE, 0.3), 1.0, 0.8, shine=0.5)
        for px in range(40, SIZE, 128):
            s.rivet(px, base + 7, 5)
    s.save(name, 1.5)


def hedge(name):
    """Low walls in the courtyard: layer upon layer of leaves cut from dark paper."""
    s = Sheet(37)
    rng = s.rng
    greens = (CARD, (0.10, 0.16, 0.15), (0.14, 0.22, 0.20), NIGHT, (0.20, 0.27, 0.25))
    for n in range(620):
        x, y = rng.random() * SIZE, rng.random() * SIZE
        a = rng.random() * math.tau
        length, width = rng.uniform(22, 38), rng.uniform(9, 15)
        c, sn = math.cos(a), math.sin(a)
        leaf = [(x + u * c - v * sn, y + u * sn + v * c) for u, v in
                ((-length, 0), (-length * 0.4, -width), (length * 0.35, -width * 0.8), (length, 0),
                 (length * 0.35, width * 0.8), (-length * 0.4, width))]
        depth = n / 620
        color = mix(INK, rng.choice(greens), 0.45 + 0.55 * depth)
        s.shadow(leaf, 4, 6, 0.5)
        if rng.random() < 0.035:
            color = mix(SAND, CARD, 0.35)
        s.paint(grown(leaf, 1.6), mix(color, BONE, 0.3), depth * 2.0 + 0.4, 0.1)
        s.paint(leaf, color, depth * 2.0 + 0.5, 0.1, (halftone(INK, 6.0, 0.0, 0.3, (c / (length * 2), sn / (length * 2))),))
        s.line((x - length * c, y - length * sn), (x + length * 0.6 * c, y + length * 0.6 * sn), 1.6, mix(color, BONE, 0.28))
    s.save(name, 1.0)


def carved(name):
    """Columns: black card with torn bone pilasters, an iron band and a hanging chain."""
    s = Sheet(47)
    s.paint(box(0, 0, SIZE, SIZE), CARD, 0.0, 0.1, (halftone(CHARCOAL, 9.0, 0.1, 0.45, (0.0, 1 / SIZE)),))
    step = SIZE / 4
    for i in range(4):
        x = i * step
        s.cut(box(x + 22, -20, step - 44, SIZE + 40), CHARCOAL, 1.2, [hatch(INK, 8, 3, 1, lambda px, py, x=x: (px - x) > 70)],
              mix(CHARCOAL, BONE, 0.5), 3, 2.6, shadow=False)
        s.line((x + 44, 0), (x + 44, SIZE), 3, SLATE, 1.5)
    for y in (SIZE * 0.5,):
        s.cut(box(-10, y - 34, SIZE + 20, 68), INK, 1.9, [halftone(CHARCOAL, 7.0, 0.05, 0.45, (0.0, 1 / 68.0))],
              STEEL, 5, 1.0, shine=0.6)
        for i in range(8):
            s.rivet(i * SIZE / 8 + 32, y, 9)
    for k in range(7):
        ly = SIZE * 0.5 + 40 + k * 26
        if k % 2:
            s.line((step, ly - 16), (step, ly + 16), 10, STEEL, 2.6, 0.7)
        else:
            s.link(step, ly, 14, 22, 0.0, 6)
    s.cut([(step * 3 - 24, 20), (step * 3 + 26, 26), (step * 3 + 20, 170), (step * 3, 148), (step * 3 - 22, 176)], WINE, 1.8,
          [halftone(ROSE, 9.0, 0.0, 0.32, (0.0, 1 / 170.0))], SAND, 2.5)
    s.save(name, 2.0)


SURFACES = {f.__name__: (lambda f=f: f(f.__name__)) for f in
            (flagstone, ashlar, rubble, coping, cracked, planks, marble, books, hedge, crystal, carved)}


def main(names=None):
    for name in names or SURFACES:
        SURFACES[name]()


if __name__ == "__main__":
    import sys
    main(sys.argv[1:])
