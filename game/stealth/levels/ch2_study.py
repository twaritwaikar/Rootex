"""Chapter 2, "The Study": Ysolde's laboratory. Plain data; the wardens here are her apprentices.

Layout, south to north (the player heads -z):
  holding cell -> two doors -> Library (west, tall north-south stacks) or Workshop (east, low
  benches you can see over but not walk through), split by a spine wall with one crossing
  -> Apparatus Hall (three doors in, looping apprentice round the great alembic)
  -> Ysolde's study (two doors in, one last apprentice).
The outermost lanes are the dark, long ways; the middle is short and lit.

Proposal (not implemented): "Borrowed Spark". Holding E beside a lamp post snuffs that lamp for
8 seconds, with a 20 second cooldown. It is the wizard ability surfacing early, and it is what the
closing dialogue pays off: the player snuffs Ysolde's own lamp in front of her. The lamp beside
the goal is the natural scripted moment for it.
"""

WARM = (1.0, 0.62, 0.25)
VIOLET = (0.70, 0.35, 1.0)
GREEN = (0.45, 1.0, 0.55)
CYAN = (0.35, 0.85, 1.0)

TALL = 3.4   # blocks sight, lamp light and the camera
BENCH = 0.9  # blocks walking only

LEVEL = {
    "id": "study",
    "chapter": 2,
    "title": "The Study",
    "objective": "Slip past the apprentices and reach Ysolde",
    "opening": [
        "You wake on a cold table, in the tower of the wizard Ysolde.",
        "Her experiments have told her enough. At dawn, she means to kill you.",
        "Something in you insists you are not her enemy. Prove it to her face.",
        "Pass her apprentices unseen and reach her in the north study.",
    ],
    "walls": [
        # outer boundary
        (0, -19.5, 15, 0.5, 3.8),
        (0, 19.5, 15, 0.5, 3.8),
        (-14.5, 0, 0.5, 19, 3.8),
        (14.5, 0, 0.5, 19, 3.8),
        # holding cell front, doors at x = -7.75 and 7.75
        (-11.5, 12.5, 2.5, 0.4, TALL),
        (0, 12.5, 6.5, 0.4, TALL),
        (11.5, 12.5, 2.5, 0.4, TALL),
        # spine between library and workshop, crossing at z = 2..4.5
        (0, -2.25, 0.4, 4.25, TALL),
        (0, 8.3, 0.4, 3.8, TALL),
        # library stacks
        (-10, 3.5, 0.5, 4.5, 3.2),
        (-5, 3.5, 0.5, 5.0, 3.2),
        # workshop benches and specimen cabinets
        (6.75, 6.5, 2.0, 0.6, BENCH),
        (6.75, 1.0, 2.0, 0.6, BENCH),
        (12.1, 4.0, 0.3, 4.0, 3.2),
        # apparatus hall front, doors at x = -12.75, 0 and 12.75
        (-6.5, -6.5, 5.0, 0.4, TALL),
        (6.5, -6.5, 5.0, 0.4, TALL),
        # the great alembic
        (0, -10.0, 1.5, 1.4, 3.0),
        # study front, doors at x = -9 and 9
        (-12, -13.5, 2.0, 0.4, TALL),
        (0, -13.5, 8.0, 0.4, TALL),
        (12, -13.5, 2.0, 0.4, TALL),
        # writing desks in the study
        (-4.5, -17.4, 1.2, 0.5, BENCH),
        (4.5, -17.4, 1.2, 0.5, BENCH),
    ],
    "pillars": [
        (-5, 15.8), (5, 15.8),
        (-9, -10.0), (9, -10.0),
    ],
    "lamps": [
        (0, 2.8, 15.2, 5.0, WARM),     # beside the table you woke on
        (-8.8, 2.8, 3.0, 5.5, WARM),   # library reading aisle
        (-2.4, 2.8, -4.6, 4.5, WARM),  # library north corner
        (6.75, 2.8, 3.7, 6.0, GREEN),  # workshop, between the benches
        (2.3, 2.8, -10.0, 6.0, VIOLET), # alembic burner, east side only
        (12.6, 2.8, -10.0, 4.0, GREEN),
        (0, 2.8, -18.2, 5.0, CYAN),    # Ysolde's lamp
    ],
    "patrols": [
        # round the eastern library stack
        [(-7.4, -3.6), (-7.4, 10.4), (-2.4, 10.4), (-2.4, -3.6)],
        # round the workshop benches
        [(3.0, 9.6), (10.4, 9.6), (10.4, -3.6), (3.0, -3.6)],
        # round the alembic
        [(-5.0, -7.8), (5.0, -7.8), (5.0, -12.3), (-5.0, -12.3)],
        # before Ysolde
        [(-8.5, -15.4), (8.5, -15.4)],
    ],
    "start": (-2.2, 14.4),
    "goal": (0, -17.8, 1.6),
    "dialogue": {
        "start": {
            "speaker": "Ysolde",
            "line": "Off my table, past my apprentices, and not one scream. Give me a reason not to finish you.",
            "choices": [
                {"text": "\"If I were your enemy, I would have struck.\"", "next": "restraint"},
                {"text": "\"I don't know what I am. Help me find out.\"", "next": "honest"},
            ],
        },
        "restraint": {
            "speaker": "Ysolde",
            "line": "A vampire with manners. How suspicious. Words are cheap, fledgling. Show me.",
            "next": "raise",
        },
        "honest": {
            "speaker": "Ysolde",
            "line": "Honesty! I did not find that in your blood. But I cannot spare you on a feeling.",
            "next": "raise",
        },
        "raise": {
            "speaker": "You",
            "line": "She lifts her hand to kill. Yours rises on its own, and her lamp bends into your palm.",
            "next": "proof",
        },
        "proof": {
            "speaker": "Ysolde",
            "line": "Wizard light. No vampire can hold it. Oh, you poor thing... somebody has been inside your head.",
            "next": "ask",
        },
        "ask": {
            "speaker": "You",
            "line": "Then everyone I trained with...?",
            "next": "deal",
        },
        "deal": {
            "speaker": "Ysolde",
            "line": "Are wizards, asleep on their feet. So, a deal. I teach you what you are. You help me wake them.",
            "choices": [
                {"text": "\"Deal. Where do we begin?\"", "next": "accept"},
                {"text": "\"And if I refuse?\"", "next": "refuse"},
            ],
        },
        "refuse": {
            "speaker": "Ysolde",
            "line": "Then you go back to the one who did this, and forget you ever asked. Will you?",
            "next": "accept",
        },
        "accept": {
            "speaker": "Ysolde",
            "line": "Good. We begin where they trained you: Weak Island, or what is left of it.",
        },
    },
    "ambience": {
        "moon_color": (0.45, 0.40, 0.75),
        "moon_strength": 0.25,
        "floor_color": (0.34, 0.27, 0.22),
        "wall_color": (0.33, 0.27, 0.38),
    },
}


if __name__ == "__main__":
    import math
    from collections import deque

    RADIUS, STEP = 0.35, 0.2

    def boxes(extra=()):
        out = [(x, z, hx, hz) for x, z, hx, hz, _ in LEVEL["walls"]]
        out += [(x, z, 0.7, 0.7) for x, z in LEVEL["pillars"]]
        out += [(x, z, 0.15, 0.15) for x, _, z, _, _ in LEVEL["lamps"]]
        return out + list(extra)

    def blocked(x, z, radius, obstacles):
        return any(math.hypot(max(abs(x - bx) - hx, 0), max(abs(z - bz) - hz, 0)) < radius
                   for bx, bz, hx, hz in obstacles)

    def crosses(a, b, box):
        """Does the segment a-b pass through the box (slab test)."""
        low, high = 0.0, 1.0
        for i in range(2):
            d = b[i] - a[i]
            near, far = box[i] - box[i + 2], box[i] + box[i + 2]
            if abs(d) < 1e-9:
                if not near <= a[i] <= far:
                    return False
                continue
            t0, t1 = sorted(((near - a[i]) / d, (far - a[i]) / d))
            low, high = max(low, t0), min(high, t1)
        return low <= high

    TALL_BOXES = [w[:4] for w in LEVEL["walls"] if w[4] >= 3.0]

    def lit(x, z):
        """Lamp light only (no lanterns), with the game's fade and hidden threshold."""
        total = 0.08
        for lx, _, lz, reach, _ in LEVEL["lamps"]:
            strength = max(0.0, min(1.0, (reach - math.hypot(x - lx, z - lz)) / (reach * 0.6)))
            if strength and not any(crosses((lx, lz), (x, z), w) for w in TALL_BOXES):
                total += strength
        return total >= 0.3

    def solve(extra=(), dark=False):
        """Grid search; returns the path length in metres, or None."""
        obstacles = boxes(extra)
        gx, gz, gr = LEVEL["goal"]
        start = (round(LEVEL["start"][0] / STEP), round(LEVEL["start"][1] / STEP))
        seen, queue = {start: 0}, deque([start])
        while queue:
            i, j = queue.popleft()
            if math.hypot(i * STEP - gx, j * STEP - gz) < gr:
                return round(seen[(i, j)] * STEP, 1)
            for n in ((i + 1, j), (i - 1, j), (i, j + 1), (i, j - 1)):
                x, z = n[0] * STEP, n[1] * STEP
                if n in seen or blocked(x, z, RADIUS, obstacles):
                    continue
                # "dark" allows lamp light only at the two places every route must end or start
                if dark and lit(x, z) and abs(z - LEVEL["start"][1]) > 4 and math.hypot(x - gx, z - gz) > 4:
                    continue
                seen[n] = seen[(i, j)] + 1
                queue.append(n)
        return None

    failures = []
    obstacles = boxes()
    for p, path in enumerate(LEVEL["patrols"]):
        for k, (ax, az) in enumerate(path):
            bx, bz = path[(k + 1) % len(path)]
            steps = int(math.hypot(bx - ax, bz - az) * 10) + 1
            for s in range(steps + 1):
                x, z = ax + (bx - ax) * s / steps, az + (bz - az) * s / steps
                if blocked(x, z, 0.45, obstacles):
                    failures.append("patrol %d hits an obstacle at (%.1f, %.1f)" % (p, x, z))
                    break

    routes = {
        "start to goal": solve(),
        "library only (workshop door shut)": solve([(7.75, 12.5, 1.3, 0.4), (0, 3.25, 0.4, 1.3)]),
        "workshop only (library door shut)": solve([(-7.75, 12.5, 1.3, 0.4), (0, 3.25, 0.4, 1.3)]),
        "dark route (no lantern light)": solve(dark=True),
    }
    for name, length in routes.items():
        print("%s: %s" % (name, "%s m" % length if length else "NO PATH"))
        if not length:
            failures.append(name)
    if blocked(*LEVEL["start"], 0.5, obstacles):
        failures.append("start is inside an obstacle")
    for name, node in LEVEL["dialogue"].items():
        for target in [node.get("next")] + [c["next"] for c in node.get("choices", [])]:
            if target and target not in LEVEL["dialogue"]:
                failures.append("dialogue %s -> missing %s" % (name, target))
    print("OK" if not failures else "FAILED:\n  " + "\n  ".join(failures))
    raise SystemExit(1 if failures else 0)
