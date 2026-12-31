#!/usr/bin/env python3
"""How loud each combat track is, moment by moment, for the AP meter's visualizer (battle/loudness.lua).

    python game/stealth/tools/gen_loudness.py

Needs the local music (game/assets/music); a track which is not there keeps its entry. Each character of an
entry is the level over 20 ms, one of 0-9a-z: 0 quiet for that track, z as loud as it gets.
"""
import array
import math
import os
import re
import sys
import wave

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
OUT = os.path.join(ROOT, "game/stealth/battle/loudness.lua")
TRACKS = (
    "game/assets/music/battle.wav",
    "game/assets/music/boss.wav",
    "game/assets/music/boss_final.wav",
)
HOP = 0.02  # seconds
# The tracks are compressed, so each is read between its own quiet and loud: percentiles of its levels
QUIET, LOUD = 0.15, 0.98
CURVE = 1.3  # above 1, the hits stand out from what is between them
DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"


def envelope(path):
    with wave.open(path, "rb") as f:
        rate, channels = f.getframerate(), f.getnchannels()
        assert f.getsampwidth() == 2, path + ": 16 bit only"
        data = array.array("h", f.readframes(f.getnframes()))
    if sys.byteorder == "big":
        data.byteswap()
    frames = len(data) // channels
    size = rate * HOP
    powers = []
    for i in range(int(math.ceil(frames / size))):
        part = data[int(i * size) * channels:int((i + 1) * size) * channels]
        powers.append(sum(v * v for v in part) / max(1, len(part)))
    db = [10 * math.log10(p + 1.0) for p in powers]
    ranked = sorted(db)
    low, high = ranked[int(len(db) * QUIET)], ranked[int(len(db) * LOUD)]
    levels = (max(0.0, min(1.0, (v - low) / max(1.0, high - low))) ** CURVE for v in db)
    return "".join(DIGITS[round(35 * v)] for v in levels), frames / rate


def main():
    old = {}
    if os.path.exists(OUT):
        text = open(OUT, encoding="utf-8").read()
        old = {m.group(1): m.group(0) for m in re.finditer(r'\t\["([^"]+)"\] = \{.*?\n\t\},', text, re.S)}
    old = {path: text for path, text in old.items() if path in TRACKS}
    for path in TRACKS:
        full = os.path.join(ROOT, path)
        if os.path.exists(full):
            levels, duration = envelope(full)
            rows = "\n".join('\t\t\t"%s",' % levels[i:i + 100] for i in range(0, len(levels), 100))
            old[path] = '\t["%s"] = {\n\t\tduration = %.4f,\n\t\tlevels = table.concat({\n%s\n\t\t}),\n\t},' % (
                path, duration, rows)
            print("%s: %.1f s, mean level %.2f" % (
                path, duration, sum(DIGITS.index(c) for c in levels) / 35.0 / len(levels)))
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("-- Loudness of the combat tracks every %g seconds, 0-9a-z, by path.\n"
                "-- Written by tools/gen_loudness.py.\nreturn {\n" % HOP
                + "\n".join(old[k] for k in sorted(old)) + "\n}\n")
    print("wrote " + OUT)


if __name__ == "__main__":
    main()
