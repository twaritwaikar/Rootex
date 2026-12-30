"""Chapter 3, Weak Island: the trainees' ruined grounds, retaken with Ysolde's help.

Three ways north: the collapsed dormitories (west, tight and dark), the old quad
(centre, short but lit by the raiders' braziers) and the training yard (east,
long, broken up by practice posts).

Proposed mechanics (not implemented):
  * The friend, Tamsin, stands visibly at the goal as a sleeping-on-their-feet sentry.
  * "Douse": Ysolde lets the player snuff one brazier for 10 seconds; wardens
    who saw it lit walk over to relight it.
"""

FIRE = (1.0, 0.48, 0.18)
WITCHLIGHT = (0.45, 0.70, 1.0)

LEVEL = {
    "id": "ch3_weak_island",
    "chapter": 3,
    "title": "Weak Island",
    "objective": "Cross the ruined grounds and wake Tamsin among the sentries.",
    "opening": [
        "Weak Island, where you learned to hunt. Now it is ash and broken stone.",
        "Ysolde says your old friend Tamsin stands guard at the far end.",
        "\"The Diamond has them,\" she says. \"A voice they know may loosen it.\"",
        "Stay out of the firelight. Put sentries to sleep; harm none of them.",
    ],
    "walls": [
        # boundary
        (0, -20.5, 16, 0.5, 3.6),
        (0, 20.5, 16, 0.5, 3.6),
        (-15.5, 0, 0.5, 20, 3.6),
        (15.5, 0, 0.5, 20, 3.6),
        # broken gatehouse
        (-8, 13, 3, 0.5, 2.2),
        (7, 13, 4, 0.5, 2.2),
        # dormitories: spine wall and staggered room walls
        (-6, 5, 0.5, 4, 2.6),
        (-6, -6, 0.5, 3, 2.6),
        (-12.5, 6, 2.5, 0.4, 2.0),
        (-8.75, 1, 2.25, 0.4, 2.4),
        (-12.5, -4, 2.5, 0.4, 2.0),
        (-8.75, -9, 2.25, 0.4, 2.4),
        # training yard fence
        (6, 7, 0.5, 3, 1.6),
        (6, -5, 0.5, 4, 1.6),
        # dry fountain and a fallen lintel in the quad
        (0, -0.5, 1.5, 1.5, 1.1),
        (-2.5, 7, 1.5, 0.4, 1.2),
        # burnt great hall
        (-9, -12, 3, 0.5, 2.8),
        (1, -11, 3, 0.5, 2.8),
        (11, -12, 2, 0.5, 2.8),
        # remains of the bell shrine around Tamsin
        (-3.5, -17.2, 0.4, 1.4, 2.4),
        (3.5, -17.2, 0.4, 1.4, 2.4),
    ],
    "pillars": [(3, 4.5), (-3, -6.5), (10, 8), (10.8, -4.8), (-11, 16), (11.5, -17)],
    "lamps": [
        (0.5, 3.0, 10.5, 6.5, FIRE),
        (3.0, 3.0, -4.5, 6.5, FIRE),
        (14.6, 3.0, 1.0, 6.0, FIRE),
        (-11.0, 3.0, -1.5, 5.0, FIRE),
        (6.5, 3.0, -13.0, 6.0, FIRE),
        (0.0, 3.0, -19.0, 4.5, WITCHLIGHT),
    ],
    "patrols": [
        [(-4, 2.5), (4, 2.5), (4, -3), (4, -7.5), (0, -7.5), (-4, -3)],
        [(-13.5, 3.5), (-7.5, 3.5)],
        [(7.8, 10.5), (7.8, -7), (13.5, -7), (13.5, 10.5)],
        [(-9.5, -14.5), (8.5, -14.8)],
    ],
    # Where the fights with the chapter's wardens are staged (build_level.py checks and dresses them)
    "hubs": [
        {"name": "Training yard", "x": 9.4, "z": 2.0, "face": "n", "room": 5.0},
        {"name": "Gatehouse court", "x": -2.0, "z": 14.5, "face": "n", "room": 4.8},
        {"name": "Great hall floor", "x": -11.5, "z": -15.5, "face": "w", "room": 4.4},
    ],
    "start": (0, 15.6),
    "goal": (0, -17.8, 1.6),
    "dialogue": {
        "start": {"speaker": "Tamsin", "line": "Halt. No one passes. The Diamond says no one.", "next": "reach"},
        "reach": {
            "speaker": "Ysolde",
            "line": "Quick, child. Give them something the Diamond cannot fake.",
            "choices": [
                {"text": "\"You owe me a rematch in this yard.\"", "next": "rematch"},
                {"text": "\"Look down, Tamsin. You have a shadow.\"", "next": "shadow"},
            ],
        },
        "rematch": {
            "speaker": "Tamsin",
            "line": "You never once beat me... I let you think you nearly did.",
            "next": "wake",
        },
        "shadow": {
            "speaker": "Tamsin",
            "line": "A shadow. Vampires cast none. Then what have I been?",
            "next": "wake",
        },
        "wake": {"speaker": "Tamsin", "line": "It's you. The night the grounds burned, I saw who led them.", "next": "name"},
        "name": {"speaker": "Tamsin", "line": "He carried the Diamond. He called himself Balthazar.", "next": "end"},
        "end": {"speaker": "Ysolde", "line": "Mogambo wore another name, once. Come, both of you. We take that stone."},
    },
    "ambience": {
        "moon_color": (0.62, 0.45, 0.62),
        "moon_strength": 0.4,
        "floor_color": (0.36, 0.33, 0.31),
        "wall_color": (0.34, 0.28, 0.27),
    },
}


if __name__ == "__main__":
    import math
    from collections import deque

    STEP = 0.25
    boxes = [w[:4] for w in LEVEL["walls"]]
    boxes += [(x, z, 0.7, 0.7) for x, z in LEVEL["pillars"]]
    boxes += [(l[0], l[2], 0.15, 0.15) for l in LEVEL["lamps"]]

    def blocked(x, z, radius, extra=()):
        return any(math.hypot(max(abs(x - bx) - hx, 0), max(abs(z - bz) - hz, 0)) < radius
                   for bx, bz, hx, hz in boxes + list(extra))

    def reachable(extra=()):
        gx, gz, goal_radius = LEVEL["goal"]
        first = tuple(round(v / STEP) for v in LEVEL["start"])
        seen, queue = {first}, deque([first])
        while queue:
            i, j = queue.popleft()
            if math.hypot(i * STEP - gx, j * STEP - gz) <= goal_radius:
                return True
            for cell in ((i + 1, j), (i - 1, j), (i, j + 1), (i, j - 1)):
                if cell not in seen and not blocked(cell[0] * STEP, cell[1] * STEP, 0.35, extra):
                    seen.add(cell)
                    queue.append(cell)
        return False

    problems = []
    if blocked(*LEVEL["start"], 0.5):
        problems.append("start is inside an obstacle")
    if blocked(*LEVEL["goal"][:2], 0.4):
        problems.append("goal is blocked")
    for number, path in enumerate(LEVEL["patrols"], 1):
        for (ax, az), (bx, bz) in zip(path, path[1:] + path[:1]):
            steps = int(math.hypot(bx - ax, bz - az) * 10) + 1
            for s in range(steps + 1):
                x, z = ax + (bx - ax) * s / steps, az + (bz - az) * s / steps
                if blocked(x, z, 0.45):
                    problems.append("patrol %d crosses an obstacle at (%.1f, %.1f)" % (number, x, z))
                    break
    if not reachable():
        problems.append("goal unreachable")
    # Each route must work with the other two sealed between z = -9 and z = 9
    sealed = {"west": (-10.5, 0, 4.5, 0.2), "centre": (0, 0, 6, 0.2), "east": (10.5, 0, 4.5, 0.2)}
    for route in sealed:
        if not reachable([box for name, box in sealed.items() if name != route]):
            problems.append("%s route is closed" % route)
    print("\n".join(problems) or "OK: goal reachable by west, centre and east; patrols clear")
    raise SystemExit(1 if problems else 0)
