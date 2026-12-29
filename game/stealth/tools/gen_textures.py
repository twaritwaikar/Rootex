"""Procedural, tiling surface textures: albedo, normal and specular maps for the levels.

Run from anywhere: python game/stealth/tools/gen_textures.py
Writes game/stealth/textures/surfaces/<name>_{albedo,normal,spec}.png. Standard library only.

Normal maps are in tangent space with +x along +u and +y along +v (down the image).
The specular map's rgb is the shine, its alpha is where water or polish mirrors the sky and lamps.
"""
import math
import os
import random
import struct
import zlib

OUT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "textures", "surfaces"))
SIZE = 512


def clamp(v, low=0.0, high=1.0):
    return low if v < low else high if v > high else v


def smooth(a, b, x):
    t = clamp((x - a) / (b - a))
    return t * t * (3 - 2 * t)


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


def fbm(seed, cells, octaves=4, stretch=1):
    total, weight, norm = [0.0] * (SIZE * SIZE), 1.0, 0.0
    for i in range(octaves):
        c = cells << i
        layer = noise(seed + i * 101, c, c * stretch)
        total = [a + b * weight for a, b in zip(total, layer)]
        norm += weight
        weight *= 0.55
    return [a / norm for a in total]


def cells(seed, count, jitter=0.85):
    """Tiling Voronoi on a count x count grid: per pixel (cell id, distance to the border in uv, dx, dy)."""
    rng = random.Random(seed)
    points = [[((i + 0.5 + (rng.random() - 0.5) * jitter) / count, (j + 0.5 + (rng.random() - 0.5) * jitter) / count)
               for i in range(count)] for j in range(count)]
    warp_x, warp_y = fbm(seed + 7, 8, 3), fbm(seed + 8, 8, 3)
    out = []
    for y in range(SIZE):
        for x in range(SIZE):
            i = y * SIZE + x
            u = x / SIZE + (warp_x[i] - 0.5) * 0.05
            v = y / SIZE + (warp_y[i] - 0.5) * 0.05
            cx, cy = int(math.floor(u * count)), int(math.floor(v * count))
            best = second = 9.0
            ident, bx, by = 0, 0.0, 0.0
            for dj in (-1, 0, 1):
                for di in (-1, 0, 1):
                    gx, gy = cx + di, cy + dj
                    px, py = points[gy % count][gx % count]
                    px += (gx // count)
                    py += (gy // count)
                    d = (u - px) * (u - px) + (v - py) * (v - py)
                    if d < best:
                        second = best
                        best, ident, bx, by = d, (gy % count) * count + gx % count, u - px, v - py
                    elif d < second:
                        second = d
            out.append((ident, math.sqrt(second) - math.sqrt(best), bx, by))
    return out


def save(name, albedo, height, spec, strength):
    """albedo: list of (r, g, b); height: list; spec: list of (shine, mirror)."""
    colors, normals = bytearray(), bytearray()
    for y in range(SIZE):
        up, down = ((y - 1) % SIZE) * SIZE, ((y + 1) % SIZE) * SIZE
        for x in range(SIZE):
            i = y * SIZE + x
            r, g, b = albedo[i]
            colors += bytes((int(clamp(r) * 255), int(clamp(g) * 255), int(clamp(b) * 255)))
            nx = -(height[y * SIZE + (x + 1) % SIZE] - height[y * SIZE + (x - 1) % SIZE]) * strength
            ny = -(height[down + x] - height[up + x]) * strength
            length = math.sqrt(nx * nx + ny * ny + 1)
            normals += bytes((int((nx / length * 0.5 + 0.5) * 255), int((ny / length * 0.5 + 0.5) * 255),
                              int((1 / length * 0.5 + 0.5) * 255)))
    half = SIZE // 2
    shine = bytearray()
    for y in range(half):
        for x in range(half):
            s, m = spec[2 * y * SIZE + 2 * x]
            v = int(clamp(s) * 255)
            shine += bytes((v, v, v, int(clamp(m) * 255)))
    png(os.path.join(OUT, name + "_albedo.png"), SIZE, SIZE, 3, colors)
    png(os.path.join(OUT, name + "_normal.png"), SIZE, SIZE, 3, normals)
    png(os.path.join(OUT, name + "_spec.png"), half, half, 4, shine)
    print("surface", name)


def blocks(seed, rows, per_row, joint, bevel):
    """Running bond masonry: per pixel (stone id, 0 in the joint rising to 1 on the face)."""
    rng = random.Random(seed)
    layout = []
    for _ in range(rows):
        widths = [rng.uniform(0.7, 1.35) for _ in range(per_row)]
        total = sum(widths)
        edges, at = [], rng.random()
        for w in widths:
            edges.append(at % 1.0)
            at += w / total
        layout.append(sorted(edges))
    wx, wy = fbm(seed + 3, 16, 3), fbm(seed + 4, 16, 3)
    out = []
    for y in range(SIZE):
        for x in range(SIZE):
            i = y * SIZE + x
            u = (x / SIZE + (wx[i] - 0.5) * 0.02) % 1.0
            v = (y / SIZE + (wy[i] - 0.5) * 0.02) % 1.0
            row = int(v * rows)
            edges = layout[row]
            index = per_row - 1
            for k, e in enumerate(edges):
                if u >= e:
                    index = k
            du = min(min(abs(u - e), 1 - abs(u - e)) for e in edges)
            dv = min(v * rows - row, row + 1 - v * rows) / rows
            out.append((row * per_row + index, smooth(joint, joint + bevel, min(du, dv))))
    return out


def shades(seed, count, low, high):
    rng = random.Random(seed)
    return [(rng.uniform(low, high), rng.uniform(-1, 1), rng.random()) for _ in range(count)]


def stonework(name, seed, rows, per_row, rough, wet_level, moss=0.0, joint=0.004, bevel=0.022):
    layout = blocks(seed, rows, per_row, joint, bevel)
    tone = shades(seed + 1, rows * per_row, 0.6, 0.95)
    grain, fine = fbm(seed + 2, 6, 5), fbm(seed + 5, 64, 2)
    puddle = fbm(seed + 9, 3, 4)
    albedo, height, spec = [], [], []
    for i, (ident, face) in enumerate(layout):
        value, hue, lift = tone[ident]
        g, f = grain[i], fine[i]
        chip = smooth(0.62, 0.72, g) * rough
        level = value * (0.8 + 0.4 * g) * (0.9 + 0.2 * f)
        if face < 0.99:
            level *= 0.42 + 0.58 * face
        r, gr, b = level * (1 + 0.05 * hue), level, level * (1 - 0.06 * hue)
        if moss:
            m = smooth(0.52, 0.66, puddle[(i + 140 * SIZE + 90) % (SIZE * SIZE)] + (1 - face) * 0.14) * moss
            r, gr, b = r * (1 - 0.35 * m), gr * (1 - 0.02 * m), b * (1 - 0.45 * m)
        water = smooth(0.56, 0.62, puddle[i] + (1 - face) * 0.08) if wet_level else 0.0
        h = face * (1.0 + 0.35 * (lift - 0.5)) + g * rough * 1.4 + f * 0.12 - chip * 0.5
        if water:
            h = h * (1 - water) + 1.05 * water
        albedo.append((r, gr, b))
        height.append(h)
        spec.append((0.25 + 0.3 * g * face + 0.4 * water, water * wet_level + 0.08 * face * (wet_level > 0)))
    save(name, albedo, height, spec, 3.2)


def cracked(name, seed):
    """Dry broken ground for the ruins, with pebbles and a few dark pools."""
    plates = cells(seed, 6)
    small = cells(seed + 20, 22, 1.0)
    grain, fine, puddle = fbm(seed + 2, 5, 5), fbm(seed + 5, 64, 2), fbm(seed + 9, 3, 4)
    tone = shades(seed + 1, 36, 0.55, 0.85)
    albedo, height, spec = [], [], []
    for i, (ident, border, _, _) in enumerate(plates):
        value, hue, lift = tone[ident]
        crack = smooth(0.002, 0.016, border)
        _, pebble_border, dx, dy = small[i]
        pebble = smooth(0.0, 0.012, pebble_border) if (small[i][0] * 37) % 11 == 0 else 0.0
        pebble *= clamp(1 - (dx * dx + dy * dy) * 2600)
        g = grain[i]
        level = value * (0.65 + 0.7 * g) * (0.85 + 0.3 * fine[i]) * (0.3 + 0.7 * crack) + pebble * 0.18
        water = smooth(0.62, 0.68, puddle[i])
        h = crack * (0.8 + 0.6 * lift) + g * 1.8 + fine[i] * 0.2 + pebble * 0.7
        if water:
            h = h * (1 - water) + 1.4 * water
        albedo.append((level * (1 + 0.04 * hue), level * 0.98, level * 0.94))
        height.append(h)
        spec.append((0.12 + 0.6 * water, 0.85 * water))
    save(name, albedo, height, spec, 3.0)


def planks(name, seed, count, mirror):
    rng = random.Random(seed)
    joints = [rng.random() for _ in range(count)]
    tone = shades(seed + 1, count * 2, 0.55, 0.92)
    wobble = fbm(seed + 2, 4, 4)
    fine = noise(seed + 3, 8, 192)
    streak = noise(seed + 4, 3, 64)
    wear = fbm(seed + 5, 4, 4)
    albedo, height, spec = [], [], []
    for y in range(SIZE):
        v = y * count / SIZE
        row = int(v)
        across = v - row
        for x in range(SIZE):
            i = y * SIZE + x
            u = x / SIZE
            part = (u - joints[row]) % 1.0
            value, hue, _ = tone[row * 2 + (part > 0.5)]
            gap = smooth(0.0, 0.05, min(across, 1 - across)) * smooth(0.0, 0.006, min(part, abs(part - 0.5), 1 - part))
            ring = 0.5 + 0.5 * math.sin((across * 5 + wobble[i] * 9 + row * 1.7) * 2.6)
            level = value * (0.72 + 0.28 * ring ** 0.6 + 0.3 * (fine[i] - 0.5) + 0.25 * (streak[i] - 0.5))
            level *= 0.8 + 0.4 * wear[i]
            level *= 0.25 + 0.75 * gap
            nail = 0.0
            for end in (0.02, 0.48, 0.52, 0.98):
                d = math.hypot((part - end) * SIZE, (across - 0.5) * SIZE / count)
                if d < 5:
                    nail = max(nail, 1 - d / 5)
            albedo.append((level * (1.0 + 0.05 * hue) * (1 - 0.6 * nail), level * 0.74 * (1 - 0.6 * nail),
                           level * 0.52 * (1 - 0.6 * nail)))
            height.append(gap + ring * 0.12 + fine[i] * 0.12 + nail * 0.3)
            spec.append((0.35 * gap + 0.3 * wear[i] + nail, mirror * gap * smooth(0.45, 0.7, wear[i])))
    save(name, albedo, height, spec, 2.4)


def marble(name, seed, tiles):
    warp, warp2, fine = fbm(seed, 3, 6), fbm(seed + 30, 5, 5), fbm(seed + 2, 48, 2)
    tone = shades(seed + 1, tiles * tiles, 0.62, 0.88)
    albedo, height, spec = [], [], []
    for y in range(SIZE):
        v = y * tiles / SIZE
        for x in range(SIZE):
            i = y * SIZE + x
            u = x * tiles / SIZE
            tx, ty = int(u), int(v)
            value, hue, lift = tone[ty * tiles + tx]
            edge = min(u - tx, tx + 1 - u, v - ty, ty + 1 - v)
            joint = smooth(0.006, 0.022, edge)
            flip = 1 if lift > 0.5 else -1
            vein = abs(math.sin(((x + flip * y) / SIZE * 3 + warp[i] * 7 + lift * 5) * math.pi))
            vein = (1 - vein) ** 9
            thin = (1 - abs(math.sin((x * 2.0 / SIZE - y * 1.0 / SIZE + warp2[i] * 6) * math.pi * 2))) ** 14
            level = value * (0.72 + 0.5 * warp[i]) * (0.95 + 0.1 * fine[i])
            r, g, b = level * (1 + 0.04 * hue), level * 0.98, level * (1.04 - 0.03 * hue)
            light = max(vein, thin * 0.6)
            r, g, b = r + light * 0.3, g + light * 0.34, b + light * 0.45
            gold = smooth(0.022, 0.014, edge) * smooth(0.006, 0.01, edge)
            r, g, b = r * (0.3 + 0.7 * joint) + gold * 0.45, g * (0.3 + 0.7 * joint) + gold * 0.32, b * (0.3 + 0.7 * joint)
            albedo.append((r, g, b))
            height.append(joint * 0.8 + fine[i] * 0.02)
            spec.append((0.6 * joint + 0.4 * light + gold, 0.55 * joint))
    save(name, albedo, height, spec, 2.0)


def books(name, seed):
    """Shelves of books between wooden uprights: the wizard's study. Covers 2.4 m square."""
    rng = random.Random(seed)
    rows, posts = 5, 2
    hues = [(0.62, 0.2, 0.18), (0.2, 0.34, 0.5), (0.24, 0.42, 0.28), (0.66, 0.5, 0.24), (0.4, 0.24, 0.46),
            (0.45, 0.3, 0.2), (0.7, 0.64, 0.5)]
    shelves = []
    for _ in range(rows):
        row, x = [None] * SIZE, 0
        while x < SIZE:
            w = rng.randint(9, 24)
            if rng.random() < 0.07:
                x += w
                continue
            book = (rng.choice(hues), rng.uniform(0.55, 0.92), x, w, rng.uniform(0.75, 1.15), rng.random())
            for k in range(x, min(SIZE, x + w)):
                row[k] = book
            x += w
        shelves.append(row)
    grain = noise(seed + 2, 6, 160)
    fine = fbm(seed + 3, 32, 3)
    albedo, height, spec = [], [], []
    step = SIZE / rows
    for y in range(SIZE):
        row = min(rows - 1, int(y / step))
        down = y - row * step
        for x in range(SIZE):
            i = y * SIZE + x
            post = x % (SIZE // posts)
            board = down > step - 14
            if board or post < 16:
                level = 0.5 + 0.3 * grain[i if not board else (x * SIZE + y) % (SIZE * SIZE)]
                edge = smooth(0, 4, step - down if board else min(post, 16 - post))
                albedo.append((level * 0.9, level * 0.6, level * 0.38))
                height.append(3.0 + edge * 0.8)
                spec.append((0.4, 0.0))
                continue
            book = shelves[row][x]
            top = (step - 14) * (1 - 0.82 * book[1]) if book else 0
            if not book or down < top:
                shade = 0.06 + 0.1 * fine[i]
                albedo.append((shade, shade * 0.8, shade * 0.7))
                height.append(0.0)
                spec.append((0.05, 0.0))
                continue
            color, _, left, width, light, band = book
            s = (x - left) / width
            round_ = math.sqrt(max(0.0, 1 - (2 * s - 1) ** 2))
            tall = (down - top) / (step - 14 - top)
            gilt = 1.0 if (abs(tall - 0.14) < 0.022 or abs(tall - 0.82) < 0.022 or
                           (band > 0.5 and abs(tall - 0.34) < 0.05 and 0.2 < s < 0.8)) else 0.0
            level = light * (0.6 + 0.4 * round_) * (0.85 + 0.3 * fine[i])
            albedo.append(tuple(c * level * (1 - gilt) + g * gilt * (0.5 + 0.5 * round_)
                                for c, g in zip(color, (0.85, 0.68, 0.3))))
            height.append(1.0 + round_ * 1.6)
            spec.append((0.2 + gilt * 0.8, 0.0))
    save(name, albedo, height, spec, 1.6)


def hedge(name, seed):
    """Clipped yew: overlapping leaves."""
    rng = random.Random(seed)
    base = fbm(seed + 1, 6, 4)
    albedo = [(0.05 + 0.08 * b, 0.09 + 0.13 * b, 0.07 + 0.08 * b) for b in base]
    height = [b * 2.0 for b in base]
    spec = [(0.05, 0.0)] * (SIZE * SIZE)
    for n in range(3200):
        cx, cy = rng.random() * SIZE, rng.random() * SIZE
        angle = rng.random() * math.tau
        length, width = rng.uniform(10, 17), rng.uniform(4.5, 7)
        cos, sin = math.cos(angle), math.sin(angle)
        depth = n / 3200
        big = base[int(cy) * SIZE + int(cx)]
        light = (0.45 + 0.55 * depth) * (0.55 + 0.9 * big) * rng.uniform(0.8, 1.15)
        warm = rng.random()
        reach = int(length) + 1
        for dy in range(-reach, reach + 1):
            for dx in range(-reach, reach + 1):
                a, b = (dx * cos + dy * sin) / length, (-dx * sin + dy * cos) / width
                d = a * a + b * b
                if d >= 1:
                    continue
                i = ((int(cy) + dy) % SIZE) * SIZE + (int(cx) + dx) % SIZE
                rib = max(0.0, 1 - abs(b) * 7)
                level = light * (0.75 + 0.25 * (1 - d) + 0.2 * rib)
                albedo[i] = (level * (0.2 + 0.16 * warm), level * 0.46, level * (0.3 - 0.1 * warm))
                height[i] = depth * 3.0 + big * 2.0 + (1 - d) * 1.2 - rib * 0.3
                spec[i] = (0.3 * (1 - d), 0.0)
    save(name, albedo, height, spec, 1.1)


def crystal(name, seed):
    """Faceted dark stone with lit seams, for the Diamond's vault."""
    big = cells(seed, 5, 1.0)
    grain, fine = fbm(seed + 2, 6, 4), fbm(seed + 3, 48, 2)
    tone = shades(seed + 1, 25, 0.45, 0.85)
    tilt = random.Random(seed + 4)
    slopes = [(tilt.uniform(-6, 6), tilt.uniform(-6, 6)) for _ in range(25)]
    albedo, height, spec = [], [], []
    for i, (ident, border, dx, dy) in enumerate(big):
        value, hue, _ = tone[ident]
        seam = smooth(0.004, 0.018, border)
        level = value * (0.75 + 0.5 * grain[i]) * (0.92 + 0.16 * fine[i])
        lit = 1 - seam
        albedo.append((level * (0.92 + 0.1 * hue) * seam + lit * 0.45, level * 0.86 * seam + lit * 0.35,
                       level * 1.08 * seam + lit * 0.8))
        sx, sy = slopes[ident]
        height.append(smooth(0.0, 0.05, border) * 1.2 + (dx * sx + dy * sy) * 1.4)
        spec.append((0.7 * seam + lit, 0.25 * seam))
    save(name, albedo, height, spec, 2.2)


def carved(name, seed):
    """Fluted column stone with a band every metre and a half."""
    grain, fine = fbm(seed, 5, 5), fbm(seed + 1, 64, 2)
    albedo, height, spec = [], [], []
    for y in range(SIZE):
        v = y / SIZE
        for x in range(SIZE):
            i = y * SIZE + x
            u = x / SIZE
            flute = abs(math.sin(u * math.pi * 7)) ** 0.6
            band = smooth(0.11, 0.095, abs(v - 0.5))
            stud = clamp(1 - math.hypot((u * 7) % 1 - 0.5, (v - 0.5) * 7) * 3.2) * band
            groove = smooth(0.006, 0.012, abs(abs(v - 0.5) - 0.075))
            h = flute * (1 - band) + band * 1.3 * groove + stud * 0.8 + grain[i] * 0.5
            level = (0.5 + 0.4 * grain[i]) * (0.9 + 0.2 * fine[i]) * (0.72 + 0.28 * max(flute, band)) * (0.6 + 0.4 * groove)
            albedo.append((level, level * 0.98, level * 0.97))
            height.append(h)
            spec.append((0.25 + 0.3 * stud + 0.2 * band, 0.0))
    save(name, albedo, height, spec, 3.0)


SURFACES = {
    "flagstone": lambda: stonework("flagstone", 3, 6, 4, 0.35, 0.9, moss=0.5),
    "ashlar": lambda: stonework("ashlar", 17, 5, 3, 0.45, 0.0, moss=0.35),
    "rubble": lambda: stonework("rubble", 29, 7, 4, 1.0, 0.0, joint=0.006, bevel=0.035),
    "coping": lambda: stonework("coping", 41, 3, 2, 0.3, 0.0),
    "cracked": lambda: cracked("cracked", 5),
    "planks": lambda: planks("planks", 11, 10, 0.45),
    "marble": lambda: marble("marble", 23, 3),
    "books": lambda: books("books", 31),
    "hedge": lambda: hedge("hedge", 37),
    "crystal": lambda: crystal("crystal", 43),
    "carved": lambda: carved("carved", 47),
}


def main(names=None):
    os.makedirs(OUT, exist_ok=True)
    for name in names or SURFACES:
        SURFACES[name]()


if __name__ == "__main__":
    import sys
    main(sys.argv[1:])
