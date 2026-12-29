"""Chapter 4, "The Diamond": Balthazar's hall on his island. The hardest level.

Layout, south (+z) to north (-z):
  Antechamber   one sentry sweeping the width; three gates north.
  West cloister dark but cramped, a warden looping around two pillars.
  Nave          the short way, straight up the middle, under two bright lamps.
  East cloister long sight lines, a warden pacing it, two lamps to skirt.
  Sanctum       a sentry crossing the front, then the vault, entered only from
                the west or east side, with one warden circling the Diamond.
The cloisters each have a side door into the nave, so routes can be swapped.

Proposed mechanic (not implemented), "the Diamond's pulse": every 12 seconds the
Diamond flares for 2 seconds and anyone not behind a wall or pillar counts as
fully lit. A one second hum and a swelling glow warn of it. It would need a
timer in the director and a visibility override in world.lua.
"""

STONE_LIGHT = (1.0, 0.55, 0.3)
COLD_LIGHT = (0.75, 0.55, 1.0)
DIAMOND_LIGHT = (0.6, 0.9, 1.0)

LEVEL = {
    "id": "ch4_diamond",
    "chapter": 4,
    "title": "The Diamond",
    "objective": "Reach the Diamond in Balthazar's vault and break the hypnosis.",
    "opening": [
        "Balthazar's island. No one has left it in centuries.",
        "His wardens are wizards like you, dreaming they are vampires.",
        "Ysolde's charm keeps your head clear. Not for long.",
        "Cross the hall. Let them sleep. Break the Diamond's hold.",
    ],
    # x, z, half x, half z, height
    "walls": [
        # Outer boundary
        (0, -24.5, 19, 0.5, 4.5),
        (0, 24.5, 19, 0.5, 4.5),
        (-18.5, 0, 0.5, 24, 4.5),
        (18.5, 0, 0.5, 24, 4.5),
        # South gates: west (x -15..-12), middle (-1.5..1.5), east (12..15)
        (-16.5, 14, 1.5, 0.5, 3.0),
        (-6.75, 14, 5.25, 0.5, 3.0),
        (6.75, 14, 5.25, 0.5, 3.0),
        (16.5, 14, 1.5, 0.5, 3.0),
        # Cloister walls, each with a side door at z 1..4
        (-8, 8.75, 0.5, 4.75, 3.0),
        (-8, -3.5, 0.5, 4.5, 3.0),
        (8, 8.75, 0.5, 4.75, 3.0),
        (8, -3.5, 0.5, 4.5, 3.0),
        # North gates: west (x -17..-14), middle (-2..2), east (14..17)
        (-17.5, -8.5, 0.5, 0.5, 3.0),
        (-8, -8.5, 6, 0.5, 3.0),
        (8, -8.5, 6, 0.5, 3.0),
        (17.5, -8.5, 0.5, 0.5, 3.0),
        # The vault: closed to the south and north, doors west and east
        (0, -13, 6.5, 0.5, 3.0),
        (0, -22, 6.5, 0.5, 3.0),
        (-6, -15, 0.5, 1.5, 3.0),
        (-6, -20.5, 0.5, 1.0, 3.0),
        (6, -15, 0.5, 1.5, 3.0),
        (6, -20.5, 0.5, 1.0, 3.0),
        # Low plinth holding the Diamond
        (0, -20.6, 0.5, 0.5, 1.0),
    ],
    "pillars": [
        (-9, 19), (-3.5, 17), (3.5, 17), (9, 19),          # antechamber
        (-13, 8), (-13, -1),                               # west cloister
        (10.5, 6), (15.5, -1),                             # east cloister
        (-2.2, 7), (2.2, 2.5), (-2.2, -2),                 # nave
        (-10, -15), (10, -15), (-10, -20.5), (10, -20.5),  # sanctum
    ],
    "lamps": [
        (0, 3.0, 15.8, 5.0, STONE_LIGHT),     # middle gate
        (0, 3.0, 10, 7.0, STONE_LIGHT),       # nave
        (0, 3.0, -4.5, 7.0, STONE_LIGHT),     # nave
        (-9.3, 3.0, 2.5, 4.0, COLD_LIGHT),    # west side door
        (16.5, 3.0, 8, 5.5, STONE_LIGHT),     # east cloister
        (10, 3.0, -4, 5.5, STONE_LIGHT),      # east cloister
        (-7, 3.0, -10.5, 5.0, COLD_LIGHT),    # sanctum front
        (7, 3.0, -10.5, 5.0, COLD_LIGHT),
        (-12, 3.0, -20, 3.5, COLD_LIGHT),     # west flank: the darker side
        (9, 3.0, -18, 4.5, COLD_LIGHT),     # east vault door, lit
        (0, 3.0, -21.2, 6.5, DIAMOND_LIGHT),    # the Diamond itself
    ],
    "patrols": [
        [(-14, 15.2), (14, 15.2)],                                # antechamber
        [(-15.5, 11), (-10.5, 11), (-10.5, -5), (-15.5, -5)],     # west cloister
        [(13, 11), (13, -6)],                                     # east cloister
        [(-4.5, 11.5), (4.5, 11.5), (4.5, -6.5), (-4.5, -6.5)],   # nave
        [(14, -11.7), (-14, -11.7)],                              # sanctum front
        [(-3.5, -15.3), (3.5, -15.3), (3.5, -19.4), (-3.5, -19.4)],  # vault
    ],
    "start": (-6, 19.5),
    "goal": (0, -20.6, 2.0),
    "dialogue": {
        "start": {
            "speaker": "Balthazar",
            "line": "A wizard walks to my Diamond. I had a better name once. Do you know it?",
            "choices": [
                {"text": "\"Mogambo.\"", "next": "named"},
                {"text": "\"I don't care. Let them go.\"", "next": "refused"},
            ],
        },
        "named": {
            "speaker": "Balthazar",
            "line": "Mogambo. They praised him, then they forgot him. Vampires do not forget.",
            "next": "offer",
        },
        "refused": {
            "speaker": "Balthazar",
            "line": "Go where? They sleep soundly. They have a name, a coven, a purpose.",
            "next": "offer",
        },
        "offer": {
            "speaker": "Balthazar",
            "line": "You were happy as my creature. Put your hand down and you will be again.",
            "next": "charm",
        },
        "charm": {
            "speaker": "Ysolde",
            "line": "Don't you dare, fledgling. I did not nearly kill you for nothing.",
            "next": "choice",
        },
        "choice": {
            "speaker": "Balthazar",
            "line": "Break it, and every one of them wakes knowing what they did. Can you bear that?",
            "choices": [
                {"text": "\"They deserve to know who they are.\"", "next": "truth"},
                {"text": "\"I bore it. So can they.\"", "next": "borne"},
            ],
        },
        "truth": {
            "speaker": "You",
            "line": "A kind dream is still your cage. It opens tonight.",
            "next": "break",
        },
        "borne": {
            "speaker": "You",
            "line": "I woke up a wizard and I am still standing. They will not wake alone.",
            "next": "break",
        },
        "break": {
            "speaker": "You",
            "line": "Your shadow strike put them to sleep. This wakes them.",
            "next": "end",
        },
        "end": {
            "speaker": "Ysolde",
            "line": "Hear that? Whole islands yawning. Now, who is going to feed them all?",
        },
    },
    "ambience": {
        "moon_color": (0.55, 0.45, 0.9),
        "moon_strength": 0.35,
        "floor_color": (0.30, 0.28, 0.42),
        "wall_color": (0.24, 0.20, 0.32),
    },
}


# ---------------------------------------------------------------- self check
def _check(level):
    import math

    cell, player_radius, patrol_radius = 0.25, 0.35, 0.45
    walls, pillars, lamps = level["walls"], level["pillars"], level["lamps"]
    solid = [(x, z, hx, hz, h) for x, z, hx, hz, h in walls]
    solid += [(x, z, 0.7, 0.7, 3.0) for x, z in pillars]
    posts = [(l[0], l[2], 0.15, 0.15) for l in lamps]
    boxes = [b[:4] for b in solid] + posts

    def blocked(x, z, radius, extra=()):
        for bx, bz, hx, hz in boxes + list(extra):
            if math.hypot(max(abs(x - bx) - hx, 0), max(abs(z - bz) - hz, 0)) < radius:
                return True
        return False

    def occluded(a, b):
        for x, z, hx, hz, h in solid:
            lo, hi = 0.0, 1.0
            for p, q, mn, mx in ((a[0], b[0], x - hx, x + hx), (a[1], b[1], 0, h), (a[2], b[2], z - hz, z + hz)):
                d = q - p
                if abs(d) < 1e-9:
                    if not mn <= p <= mx:
                        lo, hi = 1.0, 0.0
                else:
                    t1, t2 = sorted(((mn - p) / d, (mx - p) / d))
                    lo, hi = max(lo, t1), min(hi, t2)
            if lo <= hi:
                return True
        return False

    cache = {}

    def lit(x, z):
        """Lamp light only, as world.lua computes it."""
        if (x, z) not in cache:
            total = 0.08
            for lx, ly, lz, reach, _ in lamps:
                strength = max(0, min(1, (reach - math.hypot(x - lx, z - lz)) / (reach * 0.6)))
                if strength > 0 and not occluded((lx, ly, lz), (x, 1.1, z)):
                    total += strength
            cache[(x, z)] = total >= 0.3
        return cache[(x, z)]

    def reach(extra=(), dark=False):
        gx, gz, gr = level["goal"]
        start = tuple(int(round(v / cell)) for v in level["start"])
        seen, queue = {start}, [start]
        for i, j in queue:
            x, z = i * cell, j * cell
            # The last few steps to the Diamond are allowed to be lit
            if math.hypot(x - gx, z - gz) < gr:
                return True
            for n in ((i + 1, j), (i - 1, j), (i, j + 1), (i, j - 1)):
                nx, nz = n[0] * cell, n[1] * cell
                if n in seen or blocked(nx, nz, player_radius, extra):
                    continue
                if dark and math.hypot(nx - gx, nz - gz) > 5.5 and lit(nx, nz):
                    continue
                seen.add(n)
                queue.append(n)
        return False

    def plug(x, z):
        return (x, z, 1.6, 0.6)

    south = {"west": plug(-13.5, 14), "middle": plug(0, 14), "east": plug(13.5, 14)}
    results = {"start reaches goal": reach(), "a route stays out of lamp light": reach(dark=True)}
    for name in south:
        closed = [box for other, box in south.items() if other != name]
        results["reachable using only the %s south gate" % name] = reach(closed)
    for name, x in (("west", -6), ("east", 6)):
        results["reachable with the %s vault door shut" % name] = reach([(x, -18, 0.6, 1.6)])

    bad = []
    for n, path in enumerate(level["patrols"], 1):
        for i, (ax, az) in enumerate(path):
            bx, bz = path[(i + 1) % len(path)]
            steps = int(math.hypot(bx - ax, bz - az) * 10) + 1
            for s in range(steps + 1):
                x, z = ax + (bx - ax) * s / steps, az + (bz - az) * s / steps
                if blocked(x, z, patrol_radius):
                    bad.append((n, round(x, 1), round(z, 1)))
                    break
    results["patrols clear of walls"] = not bad
    results["start is free"] = not blocked(*level["start"], 0.5)
    results["start is dark"] = not lit(*level["start"])

    nodes = level["dialogue"]
    links = [c["next"] for node in nodes.values() for c in node.get("choices", [])]
    links += [node["next"] for node in nodes.values() if "next" in node]
    results["dialogue links resolve"] = all(link in nodes for link in links)

    for name, ok in results.items():
        print("%s  %s" % ("ok  " if ok else "FAIL", name))
    if bad:
        print("blocked patrol points (patrol, x, z):", bad)
    return all(results.values())


if __name__ == "__main__":
    raise SystemExit(0 if _check(LEVEL) else 1)
