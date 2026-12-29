"""Paper cut-out set dressing: flat silhouettes beyond the walls, torn banners and iron chains on them.

build_level.py writes the meshes to models/cutouts and places them. None of it collides, casts shadows
or blocks sight: it is only there to be looked at.
"""
import math
import os
import random

# Unlit paper colours (fog lays the night over the far ones)
MATERIALS = {
    "cut_ink": (0.012, 0.008, 0.015),
    "cut_plum": (0.060, 0.026, 0.055),
    "cut_rim": (0.230, 0.180, 0.140),
    "cut_amber": (0.950, 0.560, 0.100),
    "cut_rose": (0.400, 0.055, 0.120),
    "cut_bone": (0.420, 0.370, 0.290),
    "cut_iron": (0.110, 0.095, 0.110),
}


def torn(points, rough, rng, step=0.35):
    out = []
    for (x0, y0), (x1, y1) in zip(points, points[1:] + points[:1]):
        length = math.hypot(x1 - x0, y1 - y0)
        n = max(1, int(length / step))
        nx, ny = -(y1 - y0) / max(length, 1e-6), (x1 - x0) / max(length, 1e-6)
        for i in range(n):
            d = rng.uniform(-rough, rough) if i else 0.0
            out.append((x0 + (x1 - x0) * i / n + nx * d, y0 + (y1 - y0) * i / n + ny * d))
    return out


def area(a, b, c):
    return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])


def triangles(points):
    """Ear clipping of a simple polygon."""
    pts = list(points)
    if sum(x0 * y1 - x1 * y0 for (x0, y0), (x1, y1) in zip(pts, pts[1:] + pts[:1])) < 0:
        pts.reverse()
    out = []
    while len(pts) > 3:
        for i in range(len(pts)):
            a, b, c = pts[i - 1], pts[i], pts[(i + 1) % len(pts)]
            if area(a, b, c) <= 1e-9:
                continue
            if any(p not in (a, b, c) and area(a, b, p) >= 0 and area(b, c, p) >= 0 and area(c, a, p) >= 0 for p in pts):
                continue
            out.append((a, b, c))
            del pts[i]
            break
        else:
            del pts[0]  # a degenerate sliver left by the tearing
    out.append(tuple(pts))
    return out


def obj(polygons):
    """A flat mesh in the XY plane, visible from both sides."""
    lines, count = [], 0
    for polygon in polygons:
        for tri in triangles(polygon):
            for x, y in tri:
                lines.append("v %.4f %.4f 0" % (x, y))
                lines.append("vt %.4f %.4f" % (x, y))
            v = [count + 1, count + 2, count + 3]
            count += 3
            lines.append("f %d/%d/1 %d/%d/1 %d/%d/1" % (v[0], v[0], v[1], v[1], v[2], v[2]))
            lines.append("f %d/%d/2 %d/%d/2 %d/%d/2" % (v[2], v[2], v[1], v[1], v[0], v[0]))
    return "vn 0 0 1\nvn 0 0 -1\n" + "\n".join(lines) + "\n"


def bar(a, b, wa, wb):
    dx, dy = b[0] - a[0], b[1] - a[1]
    d = math.hypot(dx, dy)
    nx, ny = -dy / d / 2, dx / d / 2
    return [(a[0] + nx * wa, a[1] + ny * wa), (a[0] - nx * wa, a[1] - ny * wa),
            (b[0] - nx * wb, b[1] - ny * wb), (b[0] + nx * wb, b[1] + ny * wb)]


def tree(rng):
    out = []

    def grow(x, y, angle, length, width, depth):
        end = (x + math.sin(angle) * length, y + math.cos(angle) * length)
        out.append(bar((x, y), end, width, width * 0.55))
        if depth:
            for side in (-1, 1):
                grow(end[0] - math.sin(angle) * length * rng.uniform(0, 0.25), end[1] - math.cos(angle) * length * rng.uniform(0, 0.25),
                     angle + side * rng.uniform(0.35, 1.0), length * rng.uniform(0.6, 0.8), width * 0.55, depth - 1)

    grow(0, 0, rng.uniform(-0.12, 0.12), 3.0, 0.55, 3)
    return out


def shapes():
    """name: polygons, about 8 m tall with the foot at the origin. Also "<name>_glow": lit windows."""
    rng = random.Random(77)
    found = {}
    found["tower"] = [torn([(-1.5, 0), (1.5, 0), (1.15, 5.6), (1.6, 5.8), (1.5, 6.2), (0.15, 9.4), (0.1, 10.2),
                            (-0.1, 10.2), (-0.15, 9.4), (-1.5, 6.2), (-1.6, 5.8), (-1.15, 5.6)], 0.07, rng)]
    found["tower_glow"] = [[(-0.25, 4.2), (0.25, 4.2), (0.25, 4.9), (0, 5.2), (-0.25, 4.9)],
                           [(0.35, 2.2), (0.6, 2.2), (0.6, 2.7), (0.35, 2.7)]]
    found["spire"] = [torn([(-2.2, 0), (2.2, 0), (1.3, 3.4), (1.9, 3.5), (0.9, 5.2), (0.75, 7.0), (0.2, 8.0),
                            (-0.1, 11.0), (-0.35, 8.0), (-1.0, 7.2), (-0.9, 5.0), (-1.9, 3.5), (-1.3, 3.4)], 0.12, rng)]
    found["spire_glow"] = [[(-0.5, 5.7), (-0.2, 5.7), (-0.2, 6.3), (-0.35, 6.55), (-0.5, 6.3)]]
    found["crag"] = [torn([(-5, 0), (5, 0), (4.2, 2.2), (2.9, 1.9), (2.0, 4.6), (0.9, 3.4), (-0.4, 6.0), (-1.6, 3.1),
                           (-2.6, 3.8), (-3.8, 1.6)], 0.16, rng)]
    found["tree"] = tree(random.Random(5))
    found["banner"] = [torn([(-0.55, 0), (0, 0.38), (0.55, 0), (0.6, 2.2), (-0.6, 2.2)], 0.035, rng, 0.18)]
    found["banner_rod"] = [[(-0.8, 2.18), (0.8, 2.18), (0.8, 2.3), (-0.8, 2.3)],
                           [(-0.9, 2.24), (-0.8, 2.12), (-0.7, 2.24), (-0.8, 2.36)],
                           [(0.9, 2.24), (0.8, 2.36), (0.7, 2.24), (0.8, 2.12)]]
    found["banner_mark"] = [[(0, 0.85), (0.3, 1.3), (0, 1.75), (-0.3, 1.3)]]
    # A sagging chain 4 m long, its ends at y = 0: rings seen face on between links seen edge on
    links = []
    for k in range(17):
        x = -2 + k * 0.25
        y = -0.55 * (1 - (x / 2) ** 2)
        turn = math.atan(0.55 * x / 2)
        c, s = math.cos(turn), math.sin(turn)

        def at(u, v):
            return x + u * c - v * s, y + u * s + v * c
        if k % 2:
            links.append([at(-0.19, -0.028), at(0.19, -0.028), at(0.19, 0.028), at(-0.19, 0.028)])
        else:
            outer = [at(math.cos(i * math.tau / 10) * 0.17, math.sin(i * math.tau / 10) * 0.11) for i in range(10)]
            inner = [at(math.cos(i * math.tau / 10) * 0.10, math.sin(i * math.tau / 10) * 0.05) for i in range(10)]
            links += [[outer[i], outer[(i + 1) % 10], inner[(i + 1) % 10], inner[i]] for i in range(10)]
    found["chain"] = links
    return found


def write(write_file, folder):
    for name, polygons in shapes().items():
        write_file("%s/%s.obj" % (folder, name), obj(polygons))


def place(level, add):
    """add(name, mesh, position, yaw, scale, material). The yaw turns the flat face to the courtyard."""
    rng = random.Random(100 + level["chapter"])
    walls = level["walls"]
    half_x = max(abs(x) + hx for x, _, hx, _, _ in walls)
    half_z = max(abs(z) + hz for _, z, _, hz, _ in walls)
    height = max(h for *_, h in walls)
    # side: (yaw, outward normal, along, half length, distance of the wall)
    sides = ((0.0, (0, -1), (1, 0), half_x, half_z), (math.pi, (0, 1), (1, 0), half_x, half_z),
             (math.pi / 2, (-1, 0), (0, 1), half_z, half_x), (-math.pi / 2, (1, 0), (0, 1), half_z, half_x))
    kinds = {1: ("tower", "tree", "crag", "tree"), 2: ("spire", "tower", "tower", "crag"),
             3: ("crag", "tree", "tree", "spire"), 4: ("spire", "spire", "crag", "tower")}[level["chapter"]]
    count = [0]

    def put(mesh, pos, yaw, scale, material):
        count[0] += 1
        add("Cutout%d" % count[0], mesh, pos, yaw, scale, material)

    for yaw, normal, along, half, far in sides:
        def at(s, out, y):
            return (normal[0] * (far + out) + along[0] * s, y, normal[1] * (far + out) + along[1] * s)

        # Two layers of silhouettes: black card close by, plum behind
        for layer, (out, step, material, size) in enumerate(((2.0, 7.0, "cut_ink", 0.9), (10.0, 9.0, "cut_plum", 1.5))):
            s = -half - 4 + rng.uniform(0, 3)
            while s < half + 4:
                kind = rng.choice(kinds)
                scale = size * rng.uniform(0.75, 1.15)
                depth = out + rng.uniform(0, 2.5)
                # The pale torn edge is the same shape, a little larger, just behind
                put(kind, at(s, depth + 0.12, -0.05), yaw, (scale * 1.05, scale * 1.025, 1), "cut_rim")
                put(kind, at(s, depth, 0), yaw, (scale, scale, 1), material)
                if layer == 0 and kind + "_glow" in ("tower_glow", "spire_glow"):
                    put(kind + "_glow", at(s, depth - 0.05, 0), yaw, (scale, scale, 1), "cut_amber")
                s += step * rng.uniform(0.7, 1.25)

        # Banners and chains on the inner face of the boundary wall (wall half thickness 0.5)
        inner = -1.0 - 0.1
        s = -half + 4.0
        hung = 0
        while s < half - 3:
            if hung % 2 == 0:
                drop = height - 2.55
                put("banner", at(s, inner - 0.02, drop), yaw, (1.06, 1.02, 1), "cut_rim")
                put("banner", at(s, inner - 0.04, drop), yaw, (1, 1, 1), "cut_rose" if rng.random() < 0.7 else "cut_ink")
                put("banner_mark", at(s, inner - 0.06, drop), yaw, (1, 1, 1), "cut_amber" if rng.random() < 0.5 else "cut_bone")
                put("banner_rod", at(s, inner - 0.07, drop), yaw, (1, 1, 1), "cut_iron")
            put("chain", at(s + 2.5, inner - 0.03, height - 0.35), yaw, (1.25, rng.uniform(0.7, 1.5), 1), "cut_iron")
            hung += 1
            s += 5.0
