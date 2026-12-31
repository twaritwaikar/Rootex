"""Cuts the hero's victory routines (battle/victory.lua) together from Mixamo's b-boy clips. Run by Blender:

    blender -b --factory-startup --python game/stealth/tools/gen_victory.py

Reads game/assets/models/player/animations/dance/ (Mixamo, on the player's rig: the "Breakdance Pack",
"Shuffling" and "Butterfly Twirl") and writes one clip per routine to dance/routines/. All of it is local
only. Run build_level.py afterwards.

Each routine is one clip, so the hips travel on from move to move without jumps: every move is turned and
shifted to start where the last one ended. It starts with her back to the camera, turns round, hits its
closing pose at HIT seconds (the last hit of the normal jingle) and ends facing forward. The clip's origin is
the middle of the floor the routine covers.
"""
import glob
import math
import os

import bpy
from mathutils import Matrix, Quaternion, Vector

FPS = 30
HIT = 9.54  # seconds: TRACKS.victory.last in battle/victory.lua
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
DANCE = os.path.join(ROOT, "game", "assets", "models", "player", "animations", "dance")
OUT = os.path.join(DANCE, "routines")

# A move: (file, from second, to second or None for its end, seconds of cross-fade into it).
# The first move of a routine is stretched or cut so that the closing pose lands on HIT.
POSE_CROSSED = ("breakdance ending 3", -0.9, None, 0.3)  # folds her arms
POSE_LOW = ("breakdance ending 1", -1.0, None, 0.3)  # drops, arms crossed
ROUTINES = {
    # power move: flares
    "victoryFlair": [
        ("breakdance uprock var 2", 0.0, None, 0.0),
        ("flair (3)", 0.0, None, 0.25),
        ("flair (2)", 0.0, None, 0.0),
        ("flair (2)", 0.0, None, 0.0),
        ("flair (2)", 0.0, None, 0.0),
        ("flair", 0.0, None, 0.0),
        POSE_CROSSED,
    ],
    # power move: the handstand spin ("1990")
    "victorySpin": [
        ("breakdance uprock var 2", 0.0, None, 0.0),
        ("breakdance 1990 (3)", 0.0, None, 0.25),
        ("breakdance 1990 (2)", 0.0, None, 0.0),
        ("breakdance 1990 (2)", 0.0, None, 0.0),
        ("breakdance 1990 (2)", 0.0, None, 0.0),
        ("breakdance 1990 (2)", 0.0, None, 0.0),
        ("breakdance 1990", 0.0, None, 0.0),
        POSE_CROSSED,
    ],
    # footwork: the shuffle, then a butterfly twist
    "victoryShuffle": [
        ("Shuffling", 0.0, None, 0.0),
        ("Butterfly Twirl", 0.0, None, 0.3),
        POSE_LOW,
    ],
}


def smooth(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3 - 2 * t)


def load(name):
    """The clip's pose on every frame, as {bone: (location, rotation)} in the bone's own space"""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.fbx(filepath=os.path.join(DANCE, name + ".fbx"))
    arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    first, last = (int(round(f)) for f in arm.animation_data.action.frame_range)
    frames = []
    for frame in range(first, last + 1):
        bpy.context.scene.frame_set(frame)
        frames.append({p.name.split(":")[-1]: (p.location.copy(), p.rotation_quaternion.copy())
                       for p in arm.pose.bones})
    return frames


class Rig:
    """The skeleton the routines are written on, and the space of its hips (y up, centimetres)"""

    def __init__(self):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.context.scene.render.fps = FPS
        bpy.ops.import_scene.fbx(filepath=os.path.join(DANCE, "Shuffling.fbx"))
        self.arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
        self.bones = {p.name.split(":")[-1]: p for p in self.arm.pose.bones}
        self.hips = self.bones["Hips"].bone.matrix_local.copy()
        # across the hips at rest, in the hips' own space
        across = (self.bones["LeftUpLeg"].bone.head_local - self.bones["RightUpLeg"].bone.head_local)
        self.across = self.hips.to_3x3().inverted() @ across

    def place(self, pose):
        """Hips of a source pose as (position, rotation) in armature space"""
        location, rotation = pose["Hips"]
        m = self.hips @ Matrix.LocRotScale(location, rotation, None)
        return m.translation.copy(), m.to_quaternion()

    def heading(self, rotation):
        """Which way the hips face on the floor, radians about up; 0 is the rig's forward"""
        x = rotation @ self.hips.to_quaternion().inverted() @ (self.hips.to_3x3() @ self.across)
        return math.atan2(-x.z, x.x)


def turned(position, rotation, angle, pivot, move):
    """Turned about the upright axis through pivot, then moved along the floor"""
    q = Quaternion((0, 1, 0), angle)
    p = q @ (position - pivot) + pivot + move
    return Vector((p.x, position.y, p.z)), q @ rotation


def mix(a, b, k):
    """Two poses {bone: (position, rotation)}, k of the way from a to b"""
    return {name: (a[name][0].lerp(b[name][0], k), a[name][1].slerp(b[name][1], k)) for name in a}


def build(rig, parts, clips):
    """The routine's frames as {bone: (location, rotation)}, the hips as (position, rotation) in armature space"""
    moves = []
    for name, start, end, fade in parts:
        frames = clips[name]
        a = int(round(start * FPS)) if start >= 0 else len(frames) - 1 + int(round(start * FPS))
        b = len(frames) - 1 if end is None else int(round(end * FPS))
        moves.append([frames[a:b + 1], int(round(fade * FPS))])

    hit = int(round(HIT * FPS))
    rest = sum(len(m[0]) - 1 - m[1] for m in moves[1:])
    lead = hit - rest + 1
    assert lead > 20, "the moves are longer than the jingle"
    opening = moves[0][0]
    if lead <= len(opening):
        moves[0][0] = opening[:lead]
    else:  # played slower to fill the time
        moves[0][0] = [opening[round(i * (len(opening) - 1) / (lead - 1))] for i in range(lead)]

    out = []
    for frames, fade in moves:
        frames = [dict(f) for f in frames]
        for f in frames:
            f["Hips"] = rig.place(f)
        if out:
            join = len(out) - 1 - fade
            old_p, old_q = out[join]["Hips"]
            new_p, new_q = frames[0]["Hips"]
            angle = rig.heading(old_q) - rig.heading(new_q)
            move = Vector((old_p.x - new_p.x, 0, old_p.z - new_p.z))
            for f in frames:
                f["Hips"] = turned(*f["Hips"], angle, new_p, move)
            # the old move plays on while the new one fades in
            for i in range(fade + 1):
                frames[i] = mix(out[join + i], frames[i], smooth(i / max(1, fade)))
            del out[join:]
        out.extend(frames)

    # the whole routine ends facing forward
    end_p, end_q = out[-1]["Hips"]
    angle = -rig.heading(end_q)
    for f in out:
        f["Hips"] = turned(*f["Hips"], angle, end_p, Vector((-end_p.x, 0, -end_p.z)))
    # the middle of the floor it covers is where the clip is placed
    xs, zs = [f["Hips"][0].x for f in out], [f["Hips"][0].z for f in out]
    middle = Vector(((min(xs) + max(xs)) / 2, 0, (min(zs) + max(zs)) / 2))
    for f in out:
        f["Hips"] = (f["Hips"][0] - middle, f["Hips"][1])
    # and starts with her back to the camera
    p, q = out[0]["Hips"]
    back = (math.pi - rig.heading(q) + math.pi) % (2 * math.pi) - math.pi
    for i, f in enumerate(out):
        k = 1 - smooth((i / FPS - 0.35) / 0.75)
        if k > 0:
            p = f["Hips"][0]
            f["Hips"] = turned(*f["Hips"], back * k, p, Vector((0, 0, 0)))
    return out


def lift_off_floor(rig, count):
    """Raises the hips where a cross-fade or a retargeted landing put a foot or hand through the floor"""
    scene, world = bpy.context.scene, rig.arm.matrix_world
    deep = []
    for i in range(count):
        scene.frame_set(i + 1)
        deep.append(max(0.0, -0.02 - min((world @ p.head).z for p in rig.arm.pose.bones)))
    # eased in and out, never less than is needed
    wide = [max(deep[max(0, i - 4):i + 5]) for i in range(count)]
    lift = [sum(wide[max(0, i - 4):i + 5]) / len(wide[max(0, i - 4):i + 5]) for i in range(count)]
    hips = rig.bones["Hips"]
    up = rig.hips.to_3x3().inverted() @ (world.to_3x3().inverted() @ Vector((0, 0, 1)))
    for i in range(count):
        if lift[i] > 0:
            scene.frame_set(i + 1)
            hips.location = hips.location + up * lift[i]
            hips.keyframe_insert("location", frame=i + 1)


def write(rig, name, frames):
    arm = rig.arm
    arm.animation_data_clear()
    arm.animation_data_create()
    arm.animation_data.action = bpy.data.actions.new(name)
    to_hips = rig.hips.inverted()
    previous = {}
    for i, frame in enumerate(frames):
        for bone, pose in rig.bones.items():
            if bone not in frame:
                continue
            location, rotation = frame[bone]
            if bone == "Hips":
                basis = to_hips @ Matrix.LocRotScale(location, rotation, None)
                location, rotation = basis.translation, basis.to_quaternion()
            if bone in previous:
                rotation.make_compatible(previous[bone])
            previous[bone] = rotation.copy()
            pose.rotation_mode = "QUATERNION"
            pose.location, pose.rotation_quaternion = location, rotation
            pose.keyframe_insert("location", frame=i + 1)
            pose.keyframe_insert("rotation_quaternion", frame=i + 1)
    scene = bpy.context.scene
    scene.frame_start, scene.frame_end = 1, len(frames)
    lift_off_floor(rig, len(frames))
    # The exporter writes the pose on the current frame as the skeleton's own, which the engine takes for the
    # T pose it measures the keys from: frame 0, outside the clip, is that pose
    for pose in rig.bones.values():
        pose.location, pose.rotation_quaternion = (0, 0, 0), (1, 0, 0, 0)
        pose.keyframe_insert("location", frame=0)
        pose.keyframe_insert("rotation_quaternion", frame=0)
    scene.frame_set(0)
    bpy.ops.export_scene.fbx(filepath=os.path.join(OUT, name + ".fbx"), object_types={"ARMATURE"},
                             add_leaf_bones=False, bake_anim=True, bake_anim_use_all_actions=False,
                             bake_anim_use_nla_strips=False, bake_anim_simplify_factor=0.0)


def main():
    missing = sorted({p[0] for parts in ROUTINES.values() for p in parts
                      if not glob.glob(glob.escape(os.path.join(DANCE, p[0] + ".fbx")))})
    if missing:
        raise SystemExit("Missing in %s: %s" % (DANCE, ", ".join(missing)))
    os.makedirs(OUT, exist_ok=True)
    clips = {name: load(name) for name in {p[0] for parts in ROUTINES.values() for p in parts}}
    rig = Rig()
    for name, parts in ROUTINES.items():
        frames = build(rig, parts, clips)
        write(rig, name, frames)
        print("[victory] %s: %.2f s" % (name, (len(frames) - 1) / FPS))


main()
