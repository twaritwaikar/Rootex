"""Chapter 1, The Raid: the walled courtyard outside Ysolde's study."""

WARM = (1.0, 0.62, 0.25)

LEVEL = {
    "id": "raid",
    "chapter": 1,
    "title": "The Raid",
    "objective": "Reach the ward stone at the north door",
    "opening": [
        "Ysolde's courtyard, past midnight.",
        "Slip past the wardens to the ward stone by the north door.",
    ],
    "walls": [
        # boundary
        (0, -20.5, 16, 0.5, 3.6),
        (0, 20.5, 16, 0.5, 3.6),
        (-15.5, 0, 0.5, 20, 3.6),
        (15.5, 0, 0.5, 20, 3.6),
        # hedges
        (-6, 9, 4, 0.5, 2.6),
        (7, 5, 0.5, 4, 2.6),
        (0, -3, 5, 0.5, 2.6),
        (-10, -10, 0.5, 3.5, 2.6),
        (8, -11, 3, 0.5, 2.6),
    ],
    "pillars": [(-3, 14), (5, 13), (-11.5, 1.5), (-2, 4), (3, -10), (11.5, -4), (-4, -14.8), (5, -15.5)],
    "lamps": [
        (1, 3.0, 10, 6.5, WARM),
        (-10, 3.0, 3.5, 6.5, WARM),
        (11, 3.0, 3, 6.5, WARM),
        (-1, 3.0, -7, 6.5, WARM),
        (10.5, 3.0, -8, 6.0, WARM),
        (-8, 3.0, -16.5, 6.0, WARM),
    ],
    "patrols": [
        [(-12, 11.5), (11, 11.5)],
        [(-7, 1), (5.5, 1), (5.5, -5), (-7, -5)],
        [(-6, -12.5), (11.5, -12.8), (11.5, -17.5), (-1, -17.5), (-1, -12.5)],
    ],
    # Where the fights with the chapter's wardens are staged (build_level.py checks and dresses them)
    "hubs": [
        {"name": "South court", "x": 8.5, "z": 12.5, "face": "n", "room": 6.4},
        {"name": "Hedge walk", "x": -4.0, "z": -8.5, "face": "s", "room": 5.4},
        {"name": "Ward stone yard", "x": 9.5, "z": -14.5, "face": "w", "room": 5.4},
    ],
    "start": (0, 15.4),
    "goal": (1.4, -18.4, 1.8),
    # Scenery of the study door, and where everyone stands for the capture
    "door": (0, -19.95),
    "wardstone": (1.8, -19.3),
    "cutscene": {"npc": (0, -18.7), "player": (0, -16.6), "camera": (3.6, -15.0)},
    # Spoken only if story/raid.ink can't be used: edit the conversation there
    "dialogue": {
        "start": {"speaker": "Ysolde", "line": "Quietly done! Did you think a ward stone never wakes?", "next": "defiance"},
        "defiance": {"speaker": "You", "line": "I can't move. Let go of me, wizard!", "next": "question"},
        "question": {
            "speaker": "Ysolde",
            "line": "Let go? A vampire who walks right up to my door? No, no. Why did you come?",
            "choices": [
                {"text": "\"To take what my coven needs.\"", "next": "proud"},
                {"text": "\"I was told to. I don't know why.\"", "next": "doubt"},
            ],
        },
        "proud": {
            "speaker": "Ysolde",
            "line": "Needs! Those are somebody else's words in your mouth. We shall find out whose.",
            "next": "taken",
        },
        "doubt": {
            "speaker": "Ysolde",
            "line": "Told to? By whom, I wonder? Interesting. Very, very interesting.",
            "next": "taken",
        },
        "taken": {
            "speaker": "Ysolde",
            "line": "Hush now. Up to my tower with you. I have such a lot of experiments to try.",
        },
    },
    "ambience": {
        "moon_color": (0.42, 0.52, 0.85),
        "moon_strength": 0.45,
        "floor_color": (0.42, 0.44, 0.52),
        "wall_color": (0.36, 0.35, 0.40),
    },
}
