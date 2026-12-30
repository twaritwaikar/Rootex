"""Writes the weapon and prop meshes (OBJ + MTL) and their materials. Standard library only.

A weapon's origin is the middle of its grip and it points along +Y, with its cutting edge towards +Z.
Run from anywhere: python game/stealth/tools/gen_weapons.py
"""
import json
import math
import os

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
MODELS = "game/stealth/models/weapons"
MATERIALS = "game/stealth/materials"

# name: (colour, lit, specular intensity, specular power)
COLOURS = {
    "iron": ((0.36, 0.35, 0.36), True, 0.35, 20.0),
    "silver": ((0.78, 0.80, 0.86), True, 1.0, 60.0),
    "gold": ((0.85, 0.62, 0.22), True, 0.9, 40.0),
    "leather": ((0.22, 0.11, 0.06), True, 0.1, 10.0),
    "wood": ((0.30, 0.19, 0.10), True, 0.1, 10.0),
    "obsidian": ((0.07, 0.05, 0.11), True, 1.2, 80.0),
    "crimson": ((0.90, 0.06, 0.08), False, 0.0, 1.0),
    "violet": ((0.66, 0.30, 1.00), False, 0.0, 1.0),
    "arcane": ((0.35, 0.90, 1.00), False, 0.0, 1.0),
}


class Mesh:
    def __init__(self):
        self.faces = {}

    def face(self, material, points):
        self.faces.setdefault(material, []).append(points)

    def loft(self, material, rings):
        """Joins rings of equally many points, going round anticlockwise seen from the far end."""
        count = len(rings[0])
        for a, b in zip(rings, rings[1:]):
            for i in range(count):
                j = (i + 1) % count
                self.face(material, [a[i], a[j], b[j], b[i]])
        self.face(material, list(reversed(rings[0])))
        self.face(material, list(rings[-1]))

    def tube(self, material, sections, sides=8, centre=(0.0, 0.0)):
        """A round bar: sections are (height, radius)."""
        rings = []
        for y, r in sections:
            rings.append([(centre[0] + r * math.sin(2 * math.pi * i / sides), y,
                           centre[1] + r * math.cos(2 * math.pi * i / sides)) for i in range(sides)])
        self.loft(material, rings)

    def blade(self, material, sections):
        """A blade with a diamond cross section: (height, back edge z, front edge z, half thickness)."""
        rings = []
        for y, back, front, half in sections:
            middle = (back + front) / 2
            rings.append([(0.0, y, front), (half, y, middle), (0.0, y, back), (-half, y, middle)])
        self.loft(material, rings)

    def gem(self, material, centre, radius, height):
        x, y, z = centre
        self.loft(material, [
            [(x + s * r * math.sin(math.pi / 2 * i), y + h, z + s * r * math.cos(math.pi / 2 * i)) for i in range(4)]
            for h, r, s in ((-height, radius, 0.02), (0.0, radius, 1.0), (height, radius, 0.02))])

    def box(self, material, centre, size):
        x, y, z = centre
        w, h, d = (s / 2 for s in size)
        self.loft(material, [[(x + w, y + k, z + d), (x + w, y + k, z - d), (x - w, y + k, z - d), (x - w, y + k, z + d)]
                             for k in (-h, h)])

    def write(self, name):
        obj = ["mtllib %s.mtl" % name]
        vertex = normal = 0
        for material, faces in self.faces.items():
            obj.append("o %s_%s\nusemtl %s" % (name, material, material))
            for points in faces:
                centre = [sum(p[i] for p in points) / len(points) for i in range(3)]
                n = [0.0, 0.0, 0.0]
                for a, b in zip(points, points[1:] + points[:1]):
                    u = [a[i] - centre[i] for i in range(3)]
                    v = [b[i] - centre[i] for i in range(3)]
                    n[0] += u[1] * v[2] - u[2] * v[1]
                    n[1] += u[2] * v[0] - u[0] * v[2]
                    n[2] += u[0] * v[1] - u[1] * v[0]
                length = math.sqrt(sum(c * c for c in n)) or 1.0
                obj.extend("v %.5f %.5f %.5f" % p for p in points)
                obj.append("vt 0 0")
                obj.append("vn %.4f %.4f %.4f" % tuple(c / length for c in n))
                normal += 1
                obj.append("f " + " ".join("%d/%d/%d" % (vertex + i + 1, normal, normal) for i in range(len(points))))
                vertex += len(points)
        mtl = ["newmtl %s\nKd %.3f %.3f %.3f\nd 1.0" % ((m,) + COLOURS[m][0]) for m in self.faces]
        write("%s/%s.obj" % (MODELS, name), "\n".join(obj) + "\n")
        write("%s/%s.mtl" % (MODELS, name), "\n".join(mtl) + "\n")
        # The engine looks for (and makes empty) a material per mesh here before applying the scene's override
        for material in self.faces:
            write("game/assets/materials/%s/%s.basic.rmat" % (name, material), json.dumps(rmat(material), indent=4))


def rmat(name):
    rgb, lit, spec, power = COLOURS[name]
    if name == "crimson":
        rgb = (0.55, 0.04, 0.06)
    return {"color": {"r": rgb[0], "g": rgb[1], "b": rgb[2], "a": 1.0},
            "isLit": 1 if lit else 0, "specIntensity": spec, "specPower": power,
            # all but no rim light: it marks them as part of a character, which the boss entrance keeps
            "rim": {"r": 0.0, "g": 0.0, "b": 0.0, "a": 0.004}}


def write(path, text):
    full = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w", newline="\n") as f:
        f.write(text)


def grip(m, material, bottom=-0.065, top=0.065, radius=0.019):
    m.tube(material, [(bottom, radius * 0.95), (0.0, radius * 1.1), (top, radius)])
    for i in range(4):
        y = bottom + (top - bottom) * (i + 0.5) / 4
        m.tube("iron", [(y - 0.003, radius * 1.18), (y + 0.003, radius * 1.18)])


def dagger1():
    """The trainee's iron shiv: short, straight, plain."""
    m = Mesh()
    grip(m, "leather")
    m.tube("iron", [(-0.085, 0.015), (-0.065, 0.022)])
    m.box("iron", (0, 0.074, 0), (0.03, 0.018, 0.085))
    m.blade("iron", [(0.082, -0.022, 0.022, 0.006), (0.24, -0.02, 0.02, 0.005), (0.31, 0.0, 0.004, 0.001)])
    return m


def dagger2():
    """The crimson fang: longer, curved silver, gold guard with horns and a red stone."""
    m = Mesh()
    grip(m, "obsidian")
    m.gem("crimson", (0, -0.095, 0), 0.026, 0.028)
    m.box("gold", (0, 0.078, 0), (0.036, 0.026, 0.11))
    m.blade("gold", [(0.088, 0.045, 0.062, 0.012), (0.15, 0.078, 0.084, 0.002)])
    m.blade("gold", [(0.088, -0.062, -0.045, 0.012), (0.15, -0.084, -0.078, 0.002)])
    m.blade("silver", [(0.09, -0.026, 0.03, 0.008), (0.22, -0.024, 0.04, 0.008), (0.34, -0.004, 0.066, 0.006),
                       (0.44, 0.04, 0.082, 0.004), (0.52, 0.092, 0.096, 0.001)])
    for x in (-0.0085, 0.0085):
        m.box("crimson", (x, 0.19, 0.004), (0.002, 0.16, 0.008))
    m.gem("crimson", (0.021, 0.078, 0), 0.013, 0.016)
    m.gem("crimson", (-0.021, 0.078, 0), 0.013, 0.016)
    return m


def dagger3():
    """The umbral blade: nearly a short sword, black with a burning violet edge and a crescent guard."""
    m = Mesh()
    grip(m, "obsidian", -0.085, 0.07, 0.02)
    m.gem("violet", (0, -0.125, 0), 0.03, 0.045)
    m.box("obsidian", (0, 0.086, 0), (0.044, 0.032, 0.09))
    for side in (-1, 1):
        m.blade("silver", [(0.085, side * 0.03 - 0.022, side * 0.03 + 0.022, 0.012),
                           (0.12, side * 0.095 - 0.018, side * 0.095 + 0.018, 0.009),
                           (0.19, side * 0.13 - 0.008, side * 0.13 + 0.008, 0.005),
                           (0.25, side * 0.12 - 0.001, side * 0.12 + 0.001, 0.001)])
    shape = [(0.10, -0.028, 0.036), (0.24, -0.036, 0.052), (0.33, -0.022, 0.044), (0.37, -0.048, 0.05),
             (0.52, -0.024, 0.066), (0.66, 0.012, 0.072), (0.76, 0.064, 0.072)]
    m.blade("obsidian", [(y, b, f, 0.01) for y, b, f in shape])
    m.blade("violet", [(y, f - 0.012, f + 0.016, 0.0035) for y, b, f in shape])
    m.blade("violet", [(y, b - 0.012, b + 0.006, 0.0035) for y, b, f in shape])
    for x in (-0.0115, 0.0115):
        for y in (0.17, 0.26, 0.44, 0.55):
            m.gem("violet", (x, y, 0.008), 0.006, 0.026)
    m.gem("violet", (0.025, 0.086, 0), 0.018, 0.022)
    m.gem("violet", (-0.025, 0.086, 0), 0.018, 0.022)
    return m


def spear():
    m = Mesh()
    m.tube("wood", [(-0.75, 0.018), (0.95, 0.018)])
    m.tube("iron", [(-0.8, 0.004), (-0.75, 0.022), (-0.7, 0.019)])
    m.tube("iron", [(0.93, 0.024), (1.02, 0.02)])
    m.blade("silver", [(1.02, -0.02, 0.02, 0.012), (1.12, -0.065, 0.065, 0.011), (1.34, -0.002, 0.002, 0.001)])
    m.tube("crimson", [(0.86, 0.022), (0.92, 0.03)])
    return m


def sword():
    m = Mesh()
    grip(m, "leather", -0.09, 0.08)
    m.tube("iron", [(-0.125, 0.012), (-0.11, 0.03), (-0.09, 0.022)], 6)
    m.box("iron", (0, 0.095, 0), (0.034, 0.028, 0.22))
    m.blade("silver", [(0.108, -0.034, 0.034, 0.009), (0.72, -0.028, 0.028, 0.007), (0.86, -0.001, 0.001, 0.001)])
    return m


def mace():
    m = Mesh()
    m.tube("wood", [(-0.12, 0.022), (0.46, 0.022)])
    grip(m, "leather", -0.1, 0.09, 0.025)
    m.tube("iron", [(-0.15, 0.015), (-0.12, 0.034)])
    m.tube("iron", [(0.44, 0.03), (0.49, 0.062), (0.6, 0.062), (0.65, 0.028)])
    for side in (-1, 1):
        m.box("silver", (0, 0.545, side * 0.085), (0.022, 0.09, 0.06))
        m.box("silver", (side * 0.085, 0.545, 0), (0.06, 0.09, 0.022))
    m.gem("gold", (0, 0.69, 0), 0.022, 0.05)
    return m


def staff():
    m = Mesh()
    m.tube("wood", [(-0.85, 0.016), (-0.3, 0.021), (0.2, 0.019), (0.78, 0.025)])
    m.tube("gold", [(0.76, 0.032), (0.82, 0.045)])
    for side in (-1, 1):
        m.blade("gold", [(0.82, side * 0.035 - 0.012, side * 0.035 + 0.012, 0.009),
                         (0.93, side * 0.095 - 0.01, side * 0.095 + 0.01, 0.007),
                         (1.05, side * 0.045 - 0.001, side * 0.045 + 0.001, 0.001)])
    m.gem("arcane", (0, 0.95, 0), 0.055, 0.095)
    return m


def rapier():
    m = Mesh()
    grip(m, "leather", -0.07, 0.065, 0.016)
    m.gem("crimson", (0, -0.092, 0), 0.022, 0.024)
    m.box("gold", (0, 0.074, 0), (0.02, 0.014, 0.18))
    m.tube("gold", [(0.066, 0.055), (0.092, 0.012)], 12)
    m.blade("silver", [(0.09, -0.011, 0.011, 0.007), (0.8, -0.006, 0.006, 0.004), (0.94, -0.001, 0.001, 0.001)])
    return m


def axe():
    m = Mesh()
    m.tube("wood", [(-0.3, 0.028), (0.85, 0.03)])
    grip(m, "leather", -0.14, 0.12, 0.033)
    m.tube("iron", [(-0.34, 0.02), (-0.3, 0.045)])
    m.box("iron", (0, 0.72, 0), (0.08, 0.2, 0.09))
    for side in (-1, 1):
        edge = [(0.64, 0.04, 0.12), (0.72, 0.04, 0.2), (0.80, 0.04, 0.12)]
        m.loft("silver", [[(x, y, side * z) for x, y, z in ring] for ring in (
            [(0.016, 0.66, 0.04), (0.016, 0.78, 0.04), (-0.016, 0.78, 0.04), (-0.016, 0.66, 0.04)],
            [(0.002, 0.54, 0.27), (0.002, 0.92, 0.25), (-0.002, 0.92, 0.25), (-0.002, 0.54, 0.27)])][::side])
    m.gem("iron", (0, 0.9, 0), 0.025, 0.07)
    return m


def strap():
    """One segment of anything hanging: a unit cube."""
    m = Mesh()
    m.box("leather", (0, 0, 0), (1, 1, 1))
    return m


def ribbon():
    m = Mesh()
    m.box("crimson", (0, 0, 0), (1, 1, 1))
    return m


WEAPONS = [dagger1, dagger2, dagger3, spear, sword, mace, staff, rapier, axe, strap, ribbon]


def main():
    for make in WEAPONS:
        make().write(make.__name__)
    for name in COLOURS:
        write("%s/weapon_%s.basic.rmat" % (MATERIALS, name), json.dumps(rmat(name), indent=4) + "\n")
    print("wrote %d meshes to %s" % (len(WEAPONS), MODELS))


if __name__ == "__main__":
    main()
