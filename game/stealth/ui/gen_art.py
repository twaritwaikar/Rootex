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
    save("paper_top", 1024, 32, torn(0, 14, 1024, 12, 15, 10) + [(1024, 32), (0, 32)])
    save("paper_bottom", 1024, 32, [(0, 0), (1024, 0)] + torn(1024, 19, 0, 17, 15, 10))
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
    """The glow behind lit action points, the dot of an empty slot and the glint which runs along metal."""
    field("glow", 64, 64, lambda x, y: max(0.0, 1 - math.hypot(x - 32, y - 32) / 32) ** 1.6)
    field("dot", 32, 32, lambda x, y: smooth(14.5, 12.5, math.hypot(x - 16, y - 16)))

    def glint(x, y):
        dx, dy = abs(x - 32), abs(y - 32)
        star = max(max(0.0, 1 - dy / 2.5) * max(0.0, 1 - dx / 31), max(0.0, 1 - dx / 2.5) * max(0.0, 1 - dy / 31))
        return min(1.0, star + max(0.0, 1 - math.hypot(dx, dy) / 12) ** 1.5)

    field("glint", 64, 64, glint)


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


def wedge():
    """A torn sliver from the fighter (thin end) to a command (wide end)."""
    def f(x, y):
        t = x / 256.0
        half = 2.0 + 20.0 * t ** 1.5
        tear = 3.0 * ((x * 7 // 23) % 3 - 1) * t
        return smooth(1.0, -1.0, abs(y - 32 - tear) - half) * min(1.0, 0.25 + t * 1.5)

    field("wedge", 256, 64, f)


if __name__ == "__main__":
    main()
    motifs()
    textures()
    iron()
    wedge()
    shine()
    chain_iron()
    paper()
    print("art written to", OUT)
