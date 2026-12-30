"""The guitar the hero conjures after a won fight: an original design, black iron with a broken-chain horn.

Modelled in Blender, run headless from anywhere:
    blender --background --factory-startup --python game/stealth/tools/gen_guitar.py

Writes models/weapons/guitar.obj with the weapons' materials (tools/gen_weapons.py). The body lies in the XY
plane with its face towards +Z and the neck along +X; the bridge is at BRIDGE and the frets run from the body
to the nut at x = NUT. battle/victory.lua places the hands by these.
"""
import math
import os
import sys

import bmesh
import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen_weapons  # noqa: E402

BRIDGE, NUT = -0.10, 0.56

# Body outline, anticlockwise: a jagged lower fin, a hooked upper horn and a notched tail
BODY = [(0.13, -0.05), (0.17, -0.12), (0.10, -0.10), (0.02, -0.085), (-0.07, -0.19), (-0.10, -0.135), (-0.25, -0.20),
        (-0.215, -0.085), (-0.29, -0.045), (-0.205, -0.005), (-0.30, 0.09), (-0.19, 0.10), (-0.155, 0.165),
        (-0.06, 0.105), (0.04, 0.085), (0.13, 0.15), (0.245, 0.165), (0.175, 0.125), (0.155, 0.055), (0.15, 0.03)]
HEAD = [(0.56, -0.026), (0.63, -0.045), (0.74, -0.06), (0.70, -0.015), (0.745, 0.035), (0.66, 0.028), (0.56, 0.026)]


def solid(material, outline, back, front, bevel=0.0):
    """The outline extruded from z = back to front, its edges bevelled, added as triangles."""
    mesh = bmesh.new()
    face = mesh.faces.new([mesh.verts.new((x, y, back)) for x, y in outline])
    raised = bmesh.ops.extrude_face_region(mesh, geom=[face])["geom"]
    bmesh.ops.translate(mesh, vec=(0, 0, front - back), verts=[v for v in raised if isinstance(v, bmesh.types.BMVert)])
    bmesh.ops.recalc_face_normals(mesh, faces=mesh.faces)
    if bevel:
        bmesh.ops.bevel(mesh, geom=list(mesh.edges), offset=bevel, segments=1, affect="EDGES", clamp_overlap=True)
    bmesh.ops.triangulate(mesh, faces=mesh.faces)
    add(material, mesh)


def add(material, mesh):
    for face in mesh.faces:
        out.face(material, [tuple(v.co) for v in face.verts])
    mesh.free()


def link(material, centre, radius, thick, turn):
    """One link of a chain: a ring, `turn` radians about X."""
    bpy.ops.mesh.primitive_torus_add(major_radius=radius, minor_radius=thick, major_segments=12, minor_segments=5,
                                     location=centre, rotation=(turn, 0, 0))
    thing = bpy.context.object
    mesh = bmesh.new()
    mesh.from_mesh(thing.data)
    mesh.transform(thing.matrix_world)
    add(material, mesh)
    bpy.data.objects.remove(thing)


def inset(outline, amount):
    cx = sum(x for x, _ in outline) / len(outline)
    cy = sum(y for _, y in outline) / len(outline)
    return [(cx + (x - cx) * amount, cy + (y - cy) * amount) for x, y in outline]


out = gen_weapons.Mesh()

# Body: an iron rim under a black face, with crimson slashes across it
solid("iron", BODY, -0.028, 0.012, 0.006)
solid("obsidian", inset(BODY, 0.9), 0.004, 0.022, 0.004)
solid("crimson", [(-0.245, -0.165), (-0.17, -0.10), (-0.06, -0.085), (-0.165, -0.055)], 0.02, 0.0245)
solid("crimson", [(-0.255, 0.07), (-0.12, 0.062), (0.0, 0.05), (-0.13, 0.085)], 0.02, 0.0245)
solid("crimson", [(0.07, 0.075), (0.22, 0.152), (0.12, 0.072)], 0.02, 0.0245)

# Bridge, pickups, knobs
solid("silver", [(-0.125, -0.045), (-0.085, -0.045), (-0.085, 0.045), (-0.125, 0.045)], 0.022, 0.034, 0.003)
for x in (-0.035, 0.06):
    solid("iron", [(x - 0.022, -0.05), (x + 0.022, -0.05), (x + 0.022, 0.05), (x - 0.022, 0.05)], 0.022, 0.032, 0.003)
    solid("violet", [(x - 0.004, -0.043), (x + 0.004, -0.043), (x + 0.004, 0.043), (x - 0.004, 0.043)], 0.03, 0.0335)
for x, y in ((-0.17, -0.12), (-0.11, -0.115)):
    solid("silver", [(x + 0.014 * math.cos(a * math.pi / 4), y + 0.014 * math.sin(a * math.pi / 4)) for a in range(8)],
          0.02, 0.04, 0.002)

# Neck, fretboard, frets and inlays
solid("wood", [(0.10, -0.030), (0.57, -0.023), (0.57, 0.023), (0.10, 0.030)], -0.022, 0.014, 0.008)
solid("obsidian", [(0.10, -0.027), (NUT, -0.022), (NUT, 0.022), (0.10, 0.027)], 0.012, 0.025)
x, step = 0.15, 0.024
while x < NUT - 0.01:
    solid("silver", [(x, -0.025), (x + 0.004, -0.025), (x + 0.004, 0.025), (x, 0.025)], 0.024, 0.028)
    x += step
    step *= 1.07
for x in (0.23, 0.33, 0.44):
    solid("crimson", [(x - 0.013, 0.0), (x, -0.012), (x + 0.013, 0.0), (x, 0.012)], 0.0245, 0.0265)

# Headstock: a forked blade with pegs
solid("iron", HEAD, -0.018, 0.012, 0.004)
for i in range(3):
    px = 0.60 + 0.033 * i
    for side in (-1, 1):
        y = side * (0.036 + 0.006 * i)
        solid("silver", [(px - 0.008, y - 0.011), (px + 0.008, y - 0.011), (px + 0.008, y + 0.011),
                         (px - 0.008, y + 0.011)], -0.012, 0.004, 0.002)

# Six strings, lit so they read against the black
for i in range(6):
    y = (i - 2.5) * 0.0075
    z = 0.035
    solid("silver", [(BRIDGE, y - 0.0009), (NUT, y * 0.8 - 0.0009), (NUT, y * 0.8 + 0.0009), (BRIDGE, y + 0.0009)],
          z, z + 0.0016)

# The broken chain: hanging off the horn and the head
for i, (x, y) in enumerate(((0.245, 0.17), (0.258, 0.135), (0.262, 0.096), (0.268, 0.058))):
    link("silver" if i % 2 else "iron", (x, y, -0.004), 0.022, 0.0055, 0.0 if i % 2 else math.pi / 2.4)
for i, (x, y) in enumerate(((0.735, -0.075), (0.74, -0.112), (0.738, -0.15))):
    link("silver" if i % 2 else "iron", (x, y, -0.004), 0.022, 0.0055, 0.0 if i % 2 else math.pi / 2.4)

out.write("guitar")
print("wrote guitar.obj with %d faces" % sum(len(f) for f in out.faces.values()))
