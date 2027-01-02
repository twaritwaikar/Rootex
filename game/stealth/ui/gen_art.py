"""Draws the UI's vector shapes into ui/img. White on transparent, tinted in RCSS with image-color.

Run from anywhere: python game/stealth/ui/gen_art.py (standard library only).
"""
import math
import os
import random
import struct
import zlib

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "img")
SUB = 4


def png(name, w, h, alpha, colors=None):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            a = max(0, min(255, int(alpha[y * w + x] * 255 + 0.5)))
            raw += bytes(colors[y * w + x] if colors else (255, 255, 255))
            raw.append(a)

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    with open(os.path.join(OUT, name + ".png"), "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))


def fill(alpha, w, h, points, value=1.0):
    """Antialiased even-odd polygon fill."""
    for y in range(h):
        row = [0.0] * w
        for s in range(SUB):
            py = y + (s + 0.5) / SUB
            xs = []
            for (x0, y0), (x1, y1) in zip(points, points[1:] + points[:1]):
                if (y0 <= py) != (y1 <= py):
                    xs.append(x0 + (py - y0) / (y1 - y0) * (x1 - x0))
            xs.sort()
            for a, b in zip(xs[::2], xs[1::2]):
                a, b = max(a, 0.0), min(b, float(w))
                x = int(a)
                while x < b:
                    row[x] += (min(b, x + 1) - max(a, x)) / SUB
                    x += 1
        for x in range(w):
            if row[x]:
                i = y * w + x
                alpha[i] = alpha[i] + min(row[x], 1.0) * (value - alpha[i])


def shape(name, w, h, *polygons):
    alpha = [0.0] * (w * h)
    for p in polygons:
        fill(alpha, w, h, p)
    png(name, w, h, alpha)


def field(name, w, h, fn):
    png(name, w, h, [fn(x + 0.5, y + 0.5) for y in range(h) for x in range(w)])


def smooth(edge0, edge1, x):
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)


def paper():
    """Torn paper for the dialogue strips and the enemies' scraps: white with a grain, so that a tint
    keeps it, and the iron pin head which holds a strip up."""
    rng = random.Random(23)

    def grain(w, h):
        coarse = [[rng.random() for _ in range(w // 8 + 2)] for _ in range(h // 8 + 2)]
        out = []
        for y in range(h):
            for x in range(w):
                a, b = coarse[y // 8][x // 8], coarse[y // 8][x // 8 + 1]
                v = int(236 + 14 * (a + (b - a) * (x % 8) / 8) + rng.random() * 8 - 4)
                if rng.random() < 0.006:
                    v -= 60
                out.append((max(0, min(255, v)),) * 3)
        return out

    def torn(x0, y0, x1, y1, step, rough):
        n = max(2, int(math.hypot(x1 - x0, y1 - y0) / step))
        nx, ny = (y1 - y0), (x0 - x1)
        length = math.hypot(nx, ny)
        pts = []
        for i in range(n):
            t, d = i / n, rng.uniform(-rough, rough)
            pts.append((x0 + (x1 - x0) * t + nx / length * d, y0 + (y1 - y0) * t + ny / length * d))
        return pts

    def save(name, w, h, points):
        alpha = [0.0] * (w * h)
        fill(alpha, w, h, points)
        png(name, w, h, alpha, grain(w, h))

    save("paper", 256, 96, torn(5, 6, 249, 3, 22, 3) + torn(250, 5, 252, 90, 13, 4)
         + torn(250, 90, 6, 93, 19, 3) + torn(5, 91, 3, 7, 11, 4))
    # The UI's textures wrap, so a picture stretched larger takes a little of its far edge into its near one:
    # each tear keeps a clear row on the side which joins the strip, else that shows as a hairline past the torn
    # edge. build.py lays the tears far enough over the strip to cover it. Each torn edge ends at the same depth
    # at both corners, so that the two sides match when one wraps into the other
    top = torn(0, 14, 1024, 12, 15, 10)
    save("paper_top", 1024, 32, top + [(1024, top[0][1]), (1024, 31), (0, 31)])
    bottom = torn(1024, 19, 0, 17, 15, 10)
    save("paper_bottom", 1024, 32, [(0, 1), (1024, 1)] + bottom + [(0, bottom[0][1])])
    save("paper_fill", 512, 256, [(0, 0), (512, 0), (512, 256), (0, 256)])

    def pin(x, y):
        r = math.hypot(x - 32, y - 32)
        return smooth(29, 27, r)

    colors = []
    for y in range(64):
        for x in range(64):
            lit = smooth(26, 2, math.hypot(x - 24, y - 22))
            rim = smooth(20, 24, math.hypot(x - 32, y - 32))
            v = 34 + 150 * lit * lit + 40 * rim
            colors.append((int(v), int(v * 0.93), int(v * 0.92)))
    png("pin", 64, 64, [pin(x + 0.5, y + 0.5) for y in range(64) for x in range(64)], colors)


def main():
    os.makedirs(OUT, exist_ok=True)
    random.seed(7)
    shape("shard", 512, 128, [(34, 10), (512, 0), (478, 116), (0, 128)])
    shape("shard_l", 512, 128, [(0, 0), (500, 16), (468, 128), (26, 110)])
    # a torn comic-panel strip
    shape("jag", 512, 128, [(20, 14), (150, 4), (168, 20), (512, 0), (470, 62), (505, 66),
                            (450, 122), (260, 108), (240, 128), (0, 116), (38, 70), (6, 60)])
    shape("band", 1024, 128, [(0, 30), (90, 8), (130, 22), (1024, 0), (960, 70), (1010, 78),
                              (900, 120), (520, 108), (480, 128), (0, 112), (60, 76)])
    shape("slash", 512, 64, [(0, 40), (512, 0), (300, 40), (0, 56)])
    shape("diamond", 64, 64, [(32, 1), (63, 32), (32, 63), (1, 32)])
    shape("diamond_line", 64, 64, [(32, 1), (63, 32), (32, 63), (1, 32)], [(32, 10), (10, 32), (32, 54), (54, 32)])
    shape("arrow", 64, 64, [(4, 4), (62, 32), (4, 60), (22, 32)])
    shape("seg", 64, 32, [(12, 0), (64, 0), (52, 32), (0, 32)])
    hazard = [[(x, 0), (x + 24, 0), (x - 8, 32), (x - 32, 32)] for x in range(16, 560, 48)]
    shape("hazard", 512, 32, *hazard)

    c = 256.0

    def ring(x, y):
        r = math.hypot(x - c, y - c)
        a = math.degrees(math.atan2(y - c, x - c)) % 360
        main_ring = smooth(8, 6, abs(r - 200))
        outer = smooth(4, 2.5, abs(r - 232)) * (1.0 if (a % 90) < 62 else 0.0)
        ticks = smooth(14, 12, abs(r - 176)) * (1.0 if (a % 15) < 2.6 else 0.0)
        return max(main_ring, outer, ticks * 0.8)

    field("ring", 512, 512, ring)
    field("ring_fat", 512, 512, lambda x, y: smooth(22, 19, abs(math.hypot(x - c, y - c) - 200)))

    def dots(x, y):
        cell = 16.0
        u, v = (x + y) / math.sqrt(2), (x - y) / math.sqrt(2)
        d = math.hypot(u % cell - cell / 2, v % cell - cell / 2)
        radius = 8.5 * max(0.0, 1 - x / 512)
        return smooth(radius + 0.8, radius - 0.8, d) if radius > 0.6 else 0.0

    field("dots", 512, 256, dots)

    rays = []
    a = 0.0
    while a < 2 * math.pi:
        width = random.uniform(0.008, 0.045)
        inner = random.uniform(150, 250)
        rays.append([(c + math.cos(a) * inner, c + math.sin(a) * inner),
                     (c + math.cos(a - width) * 380, c + math.sin(a - width) * 380),
                     (c + math.cos(a + width) * 380, c + math.sin(a + width) * 380)])
        a += width + random.uniform(0.05, 0.16)
    shape("burst", 512, 512, *rays)

    def vignette(x, y):
        dx, dy = (x - 128) / 128, (y - 128) / 128
        return smooth(0.55, 1.3, math.hypot(dx, dy))

    field("vignette", 256, 256, vignette)

    blocks = []
    for _ in range(46):
        x, y = random.randrange(0, 240), random.randrange(0, 60, 4)
        w, h = random.choice((4, 8, 16, 40, 64)), random.choice((2, 3, 4, 8))
        blocks.append([(x, y), (x + w, y), (x + w, y + h), (x, y + h)])
    alpha = [0.0] * (256 * 64)
    for b in blocks:
        fill(alpha, 256, 64, b)
    png("glitch", 256, 64, alpha)


def motifs():
    """Faint background patterns, 2:1, one per level plus the bars of being caught."""
    w, h = 1024, 512

    def line(d, width):
        return smooth(width + 0.8, width - 0.8, d)

    def fade(x, y):
        return 0.25 + 0.75 * smooth(0.0, 1.0, x / w)

    def ward(x, y):
        r = math.hypot(x - 800, y - 250)
        a = math.atan2(y - 250, x - 800)
        ring = line(abs((r + 27) % 54 - 27), 3) * (1.0 if math.sin(a * 5 + r * 0.05) > -0.4 else 0.0)
        return ring * fade(x, y)

    def pages(x, y):
        v = y + x * 0.08
        column = int(x // 256)
        filled = (x % 256) < 190 - 60 * math.sin(int(v // 28) * 2.3 + column)
        return line(abs(v % 28 - 14), 2.5) * (1.0 if 24 < x % 256 and filled else 0.0) * fade(x, y)

    def waves(x, y):
        v = y + 22 * math.sin(x * 0.018 + int(y // 46) * 0.9)
        return line(abs(v % 46 - 23), 2.5) * fade(x, y)

    def facets(x, y):
        a, b = (x + y * 1.6) % 140, (x - y * 1.6) % 140
        return max(line(min(a, 140 - a), 2.2), line(min(b, 140 - b), 2.2)) * fade(x, y)

    def bars(x, y):
        u = x + 14 * math.sin(int(x // 90) * 7.0)
        return max(line(abs(u % 90 - 45), 9), line(abs(y % 250 - 40), 5))

    for name, fn in (("motif_ward", ward), ("motif_pages", pages), ("motif_waves", waves),
                     ("motif_facets", facets), ("motif_bars", bars)):
        field(name, w, h, fn)


def textures():
    """Faint marks to lay over black panels: halftone, hatching, scratches and grain. White, low
    alpha; the shard versions are cut to the shard's outline."""
    rng = random.Random(11)

    def marks(w, h):
        alpha = [0.0] * (w * h)
        # grain
        for i in range(w * h):
            r = rng.random()
            alpha[i] = r * 0.05 if r > 0.55 else 0.0
        for y in range(h):
            for x in range(w):
                i = y * w + x
                # halftone growing towards the right end
                cell = 9.0
                u, v = (x + y) / math.sqrt(2), (x - y) / math.sqrt(2)
                d = math.hypot(u % cell - cell / 2, v % cell - cell / 2)
                radius = 3.6 * smooth(0.55, 1.0, x / w)
                if radius > 0.5:
                    alpha[i] = max(alpha[i], 0.17 * smooth(radius + 0.7, radius - 0.7, d))
                # diagonal hatching at the left end and along the bottom corner
                hatch = smooth(2.2, 1.0, abs((x + y * 1.0) % 11 - 5.5))
                amount = max(smooth(0.30, 0.0, x / w), smooth(0.7, 1.0, y / h) * smooth(0.3, 0.6, x / w) * smooth(0.8, 0.6, x / w))
                alpha[i] = max(alpha[i], 0.13 * hatch * amount)
        # scratches: long thin slightly slanted lines
        for _ in range(int(w * h / 2600)):
            x0, y0 = rng.uniform(0, w), rng.uniform(0, h)
            length, slope = rng.uniform(12, 90), rng.uniform(-0.5, -0.15)
            strength = rng.uniform(0.07, 0.24)
            for step in range(int(length)):
                x, y = int(x0 + step), int(y0 + step * slope)
                if 0 <= x < w and 0 <= y < h:
                    fade = math.sin(math.pi * step / length)
                    alpha[y * w + x] = max(alpha[y * w + x], strength * fade)
        return alpha

    for name, points in (("shard", [(34, 10), (512, 0), (478, 116), (0, 128)]),
                         ("shard_l", [(0, 0), (500, 16), (468, 128), (26, 110)])):
        cover = [0.0] * (512 * 128)
        fill(cover, 512, 128, points)
        alpha = [a * c for a, c in zip(marks(512, 128), cover)]
        # a thin lit edge along the top
        for x in range(512):
            for y in range(128):
                if cover[y * 512 + x] > 0.5:
                    for k in range(2):
                        alpha[(y + k) * 512 + x] = max(alpha[(y + k) * 512 + x], 0.28 - 0.2 * x / 512)
                    break
        png(name + "_tex", 512, 128, alpha)
    png("tex_panel", 1024, 512, marks(1024, 512))
    png("tex_strip", 512, 64, marks(512, 64))


def iron():
    """A chain to run along panel edges, and the shackle which says "there is more"."""
    def link(x, y, cx, rx, ry, thick):
        # a stadium-shaped ring
        dx, dy = max(abs(x - cx) - (rx - ry), 0.0), y - 16
        return smooth(thick + 0.7, thick - 0.7, abs(math.hypot(dx, dy) - ry))

    def chain(x, y):
        u = x % 48
        flat = max(link(u, y, 16, 17, 10, 3.0), link(u - 48, y, 16, 17, 10, 3.0))
        edge = smooth(4.0, 2.6, abs(y - 16)) * smooth(15.0, 13.0, abs(u - 38))
        # a dark slit down each flat link and a shine along the top of each ring
        return max(flat * (1.0 if y < 14 else 0.75), edge)

    field("chain", 512, 32, chain)

    def shackle(x, y):
        dy = min(y - 26, 0.0)
        bow = smooth(5.7, 4.3, abs(math.hypot(x - 32, dy) - 17)) if y < 40 else 0.0
        pin = smooth(5.5, 4.0, abs(y - 42)) * smooth(27, 25, abs(x - 32))
        point = smooth(1.0, -1.0, abs(x - 32) - (62 - y) * 1.1) if 50 <= y < 62 else 0.0
        return max(bow, pin, point)

    field("shackle", 64, 64, shackle)


def shine():
    """A soft glow, the dot of an empty slot and the glint which runs along metal."""
    field("glow", 64, 64, lambda x, y: max(0.0, 1 - math.hypot(x - 32, y - 32) / 32) ** 1.6)
    field("dot", 32, 32, lambda x, y: smooth(14.5, 12.5, math.hypot(x - 16, y - 16)))

    def glint(x, y):
        dx, dy = abs(x - 32), abs(y - 32)
        star = max(max(0.0, 1 - dy / 2.5) * max(0.0, 1 - dx / 31), max(0.0, 1 - dx / 2.5) * max(0.0, 1 - dy / 31))
        return min(1.0, star + max(0.0, 1 - math.hypot(dx, dy) / 12) ** 1.5)

    field("glint", 64, 64, glint)


def baked(name, w, h, ink, marks, shade, steel):
    """Marks in steel over an ink silhouette in shade, as one picture: half the overdraw of two tinted layers.
    Clear pixels keep the ink's colour, so that filtering draws no fringe."""
    low, high = ([int(c[i:i + 2], 16) for i in (1, 3, 5)] for c in (shade, steel))
    alpha, colors = [], []
    for a, m in zip(ink, marks):
        a, m = min(a, 1.0), min(m, 1.0)
        out = m + a * (1 - m)
        share = m / out if out > 0 else 0.0
        alpha.append(out)
        colors.append(tuple(int(l + (h_ - l) * share + 0.5) for l, h_ in zip(low, high)))
    png(name, w, h, alpha, colors)


def frame():
    """The frame in the colours it has below ETHEREAL and, with build.py's TOP_FRAME, in the purple ones."""
    import build

    # one picture for levels 1 to 7, whose colours barely differ: level 4's
    looks = [("", build.theme(4))] + ([("_top", build.theme(build.LEVELS))] if build.TOP_FRAME else [])
    ink, marks, w, h = strip()
    corner, corner_marks, n = gusset()
    for suffix, colors in looks:
        baked("frame" + suffix, w, h, ink, marks, colors["shade"], colors["steel"])
        baked("corner" + suffix, n, n, corner, corner_marks, colors["shade"], colors["steel"])


def strip():
    """The collage which closes in round a fight as the hype meter climbs (battle/hype_view.lua): a strip
    for each edge of the screen, which repeats along it, and a gusset for each corner. Each is an ink
    silhouette with a layer of marks, which frame() colours. The strip's top row
    lies outermost and only its bottom shows at first: thorns and halftone, then the torn edge, the chain
    and the rivets."""
    rng = random.Random(31)
    w, h = 2048, 320

    def wavy(cells, rough):
        """A torn line which meets itself at the ends of the strip."""
        knots = [rng.uniform(-rough, rough) for _ in range(cells)]

        def at(x):
            u = (x % w) / w * cells
            i = int(u)
            return knots[i % cells] + (knots[(i + 1) % cells] - knots[i % cells]) * (u - i)

        return at

    broad, fine, broad2, fine2 = wavy(23, 17), wavy(160, 8), wavy(17, 22), wavy(128, 7)
    torn = [0.57 * h + broad(x + 0.5) + fine(x + 0.5) for x in range(w)]
    under = [0.27 * h + broad2(x + 0.5) + fine2(x + 0.5) for x in range(w)]

    def halftone(x, y, cell, radius):
        u, v = (x + y) / math.sqrt(2), (x - y) / math.sqrt(2)
        d = math.hypot(u % cell - cell / 2, v % cell - cell / 2)
        return smooth(radius + 0.8, radius - 0.8, d) if radius > 0.6 else 0.0

    # a cell which divides the strip's width along both of the grid's diagonals, so that dots meet at the seam
    cell = w / math.sqrt(2) / 80

    ink = [0.0] * (w * h)
    for y in range(h):
        for x in range(w):
            past = y + 0.5 - torn[x]
            a = smooth(0.8, -0.8, past)
            if past > 0:
                a = max(a, halftone(x + 0.5, y + 0.5, cell, cell * 0.56 * (1 - past / (0.34 * h))) * 0.92)
            ink[y * w + x] = a

    # iron thorns, long and short by turns, leaning either way
    thorns = []
    for i in range(16):
        x = (i + 0.5) * w / 16 + rng.uniform(-30, 30)
        tip = (0.99 if i % 2 == 0 else 0.82) * h - rng.uniform(0, 14)
        lean = rng.uniform(-34, 34)
        half = rng.uniform(17, 25)
        base = torn[int(x) % w] - 26
        thorns.append([(x - half, base), (x + half, base), (x + lean, tip)])
    for t in thorns:
        for shift in (-w, 0, w):
            moved = [(x + shift, y) for x, y in t]
            if max(x for x, _ in moved) > 0 and min(x for x, _ in moved) < w:
                fill(ink, w, h, moved)

    marks = [0.0] * (w * h)

    def mark(x, y, a):
        if 0 <= y < h:
            i = y * w + x % w
            marks[i] = max(marks[i], a)

    # grain, hatching and halftone on the black, by patches
    patch = wavy(29, 1.0)
    for y in range(h):
        for x in range(w):
            r = rng.random()
            a = r * 0.09 if r > 0.6 else 0.0
            if y < under[x] - 5:
                if patch(x + y * 0.7) > 0.12:
                    a = max(a, 0.2 * smooth(2.4, 1.2, abs((x + y) % 16 - 8)))
            elif y < torn[x] - 12:
                if patch(x - y * 0.9 + 700) > 0.0:
                    deep = (y - under[x]) / max(torn[x] - under[x], 1.0)
                    a = max(a, 0.3 * halftone(x + 0.5, y + 0.5, cell, cell * 0.42 * (1 - deep)))
            marks[y * w + x] = a * min(1.0, ink[y * w + x])
    # the pale edges of the torn scraps, the outer one fainter
    for x in range(w):
        for y in range(h):
            past = y + 0.5 - torn[x]
            mark(x, y, 0.95 * smooth(-6.5, -4.5, past) * smooth(0.5, -1.0, past))
            past = y + 0.5 - under[x]
            mark(x, y, 0.55 * smooth(-4.5, -3.0, past) * smooth(0.5, -1.0, past))
    for _ in range(130):
        x0, y0 = rng.uniform(0, w), rng.uniform(0, 0.5 * h)
        length, slope = rng.uniform(20, 120), rng.uniform(-0.6, -0.15)
        strength = rng.uniform(0.15, 0.45)
        for step in range(int(length)):
            mark(int(x0 + step), int(y0 + step * slope), strength * math.sin(math.pi * step / length))
    # one side of each thorn catches the light
    for (lx, by), (rx, _), (tx, ty) in thorns:
        for y in range(int(by), int(ty)):
            if y < torn[int(lx) % w]:
                continue
            u = (y + 0.5 - by) / (ty - by)
            edge = lx + (tx - lx) * u
            for k in range(5):
                mark(int(edge) + k, y, 0.8 * (1 - k / 5) * smooth(1.0, 0.7, u) + 0.1)

    def disc(cx, cy, r):
        """A rivet, lit from above on the left."""
        for y in range(int(cy - r - 2), int(cy + r + 3)):
            for x in range(int(cx - r - 2), int(cx + r + 3)):
                d = math.hypot(x + 0.5 - cx, y + 0.5 - cy)
                edge = smooth(r + 0.8, r - 0.8, d)
                if edge > 0:
                    lit = smooth(r * 1.7, 0.0, math.hypot(x + 0.5 - cx + r * 0.4, y + 0.5 - cy + r * 0.45))
                    mark(x, y, edge * (0.2 + 0.8 * lit))

    for i in range(16):
        disc(i * w / 16 + 40, 0.11 * h, 9)

    # the chain, sagging between its hangers: face links and links seen edge on by turns
    pitch = w / 32

    def sag(x):
        return 0.385 * h + 17 * abs(math.sin(math.pi * x / (w / 4)))

    for n in range(32):
        cx = (n + 0.5) * pitch
        cy = sag(cx)
        slope = math.atan2(sag(cx + 8) - sag(cx - 8), 16)
        cos, sin = math.cos(slope), math.sin(slope)
        face = n % 2 == 0
        half, ry, tube = (44, 25, 9.0) if face else (44, 0, 8.0)
        flat = half - (ry if face else tube)
        for y in range(int(cy - 52), int(cy + 53)):
            for x in range(int(cx - 52), int(cx + 53)):
                if not 0 <= y < h:
                    continue
                px, py = x + 0.5 - cx, y + 0.5 - cy
                u, v = px * cos + py * sin, py * cos - px * sin
                du = u - max(-flat, min(flat, u))
                r = math.hypot(du, v)
                off = r - ry
                edge = smooth(tube + 1.0, tube - 0.6, abs(off))
                i = y * w + x % w
                # a gap of black round each link sets it off from what is under it
                around = smooth(tube + 6.0, tube + 3.0, abs(off))
                if around > 0 and (face or edge < 1):
                    marks[i] *= 1 - around * (1 - edge)
                    ink[i] = max(ink[i], around)
                if edge <= 0:
                    continue
                k = max(-1.0, min(1.0, off / tube))
                ny = v / r * k if r > 0 else 0.0
                lit = max(0.0, -ny * 0.75 + math.sqrt(1 - k * k) * 0.66)
                marks[i] = marks[i] * (1 - edge) + edge * min(1.0, 0.18 + 0.85 * lit ** 1.5)
    return ink, marks, w, h


def gusset():
    """The iron plate which holds the strips together in a corner (the top left one, turned for the others):
    torn along its long side, riveted, with a ring for the chains."""
    rng = random.Random(47)
    n = 384
    knots = [rng.uniform(-9, 9) for _ in range(33)]

    def torn(x, y):
        u = max(0.0, min(31.999, (x - y + n) / (2 * n) * 32))
        i = int(u)
        return x + y - (n * 0.93 + 1.4 * (knots[i] + (knots[i + 1] - knots[i]) * (u - i)))

    ink, marks = [0.0] * (n * n), [0.0] * (n * n)
    for y in range(n):
        for x in range(n):
            past = torn(x + 0.5, y + 0.5) / math.sqrt(2)
            a = smooth(0.8, -0.8, past)
            r = rng.random()
            m = r * 0.09 if r > 0.6 else 0.0
            if past < -12:
                m = max(m, 0.17 * smooth(2.4, 1.2, abs((x - y) % 16 - 8)) * smooth(-120, -12, past))
            m = max(m, 0.95 * smooth(-6.5, -4.5, past) * smooth(0.5, -1.0, past))
            m = max(m, 0.4 * smooth(-22.5, -21.0, past) * smooth(-18.0, -19.5, past))
            # the ring, lit on its upper side
            dx, dy = x + 0.5 - 0.28 * n, y + 0.5 - 0.28 * n
            d = math.hypot(dx, dy)
            off = d - 0.135 * n
            if abs(off) < 26:
                around = smooth(23, 19, abs(off))
                edge = smooth(15.5, 13.5, abs(off))
                k = max(-1.0, min(1.0, off / 14.5))
                lit = max(0.0, -(dy + dx * 0.4) / max(d, 1.0) * k * 0.75 + math.sqrt(1 - k * k) * 0.66)
                m = m * (1 - around) + edge * min(1.0, 0.18 + 0.85 * lit ** 1.5)
            for cx, cy in ((0.08, 0.08), (0.62, 0.1), (0.1, 0.62), (0.5, 0.3), (0.3, 0.5)):
                q = math.hypot(x + 0.5 - cx * n, y + 0.5 - cy * n)
                if q < 13:
                    lit = smooth(19, 0, math.hypot(x + 0.5 - cx * n + 4, y + 0.5 - cy * n + 5))
                    m = smooth(12.8, 11.2, q) * (0.2 + 0.8 * lit)
            ink[y * n + x] = a
            marks[y * n + x] = m * a
    return ink, marks, n


def chain_iron(w=192, h=40):
    """The chain from the fighter to the chosen command: lit iron in its own colours, the links thinning
    towards the left end, which starts inside the fighter."""
    links, x, n = [], 0.0, 0
    while x < w - 4:
        size = 0.32 + 0.68 * smooth(0.0, 0.75, x / w)
        length = 30.0 * size
        links.append((x + length / 2, length / 2, size, n % 2 == 0))
        # face links and edge-on links overlap into each other
        x += length * 0.72
        n += 1
    alpha = [0.0] * (w * h)
    colors = [(0, 0, 0)] * (w * h)
    light = (-0.35, -0.72, 0.6)
    for py in range(h):
        for px in range(w):
            x, y = px + 0.5, py + 0.5 - h / 2
            i = py * w + px
            # edge-on links lie over the face links
            for cx, half, size, face in sorted(links, key=lambda l: not l[3]):
                if face:
                    ry, tube = 11.0 * size, 3.9 * size
                    flat = max(half - ry, 0.0)
                else:
                    ry, tube = 0.0, 3.7 * size
                    flat = half - tube
                dx = x - cx
                dx -= max(-flat, min(flat, dx))
                r = math.hypot(dx, y)
                off = r - ry
                edge = smooth(tube + 1.9, tube + 0.7, abs(off))
                if edge <= 0:
                    continue
                k = max(-1.0, min(1.0, off / tube))
                nx, ny = (dx / r * k, y / r * k) if r > 0 else (0.0, 0.0)
                nz = math.sqrt(max(0.0, 1 - k * k))
                lit = max(0.0, nx * light[0] + ny * light[1] + nz * light[2])
                spec = lit ** 14
                # a second, warm bounce from below
                bounce = max(0.0, ny) ** 3 * 0.5
                rim = smooth(tube + 0.3, tube - 0.5, abs(off))
                rgb = []
                for dark, mid, warm in ((38, 176, 120), (34, 172, 84), (44, 190, 50)):
                    v = (dark + (mid - dark) * lit + (255 - mid) * spec * 1.4 + warm * bounce) * rim + 8 * (1 - rim)
                    rgb.append(max(0, min(255, int(v))))
                colors[i] = tuple(int(colors[i][c] * (1 - edge) + rgb[c] * edge) if alpha[i] else rgb[c] for c in range(3))
                alpha[i] = max(alpha[i], edge)
            alpha[i] *= smooth(0.0, 0.22, x / w)
    png("chain_iron", w, h, alpha, colors)


if __name__ == "__main__":
    main()
    motifs()
    textures()
    iron()
    shine()
    chain_iron()
    paper()
    frame()
    print("art written to", OUT)
