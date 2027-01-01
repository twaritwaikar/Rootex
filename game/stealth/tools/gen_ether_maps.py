"""Writes battle/ether_maps.lua: the beat map of each instrument for the ether combat, timings only.

Reads the maps saved from the beat mapper (a folder per song: one JSON file per track and tracks.json), by
default Documents/TheRaid-stems/beatmaps. Only the snapped times (`at`, `len`) and the lane are kept, no
audio. The maps are not changed by the difficulty: the game snaps them as it plays (battle/ether_rules.lua).
Run from anywhere: python game/stealth/tools/gen_ether_maps.py [beatmaps folder] (standard library only).
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "battle", "ether_maps.lua")
SOURCE = os.path.join(os.path.expanduser("~"), "Documents", "TheRaid-stems", "beatmaps")
SONGS = ["boss"]
# a track's name in the mapper -> the stem which plays it (game/assets/music/stems/<song>/<stem>.wav)
STEMS = {"Drums": "drums", "Bass": "bass", "Guitar": "guitar", "Synth": "other", "Piano": "piano",
         "Choir": "vocals"}


def track(folder, file):
    with open(os.path.join(folder, file), encoding="utf-8") as f:
        data = json.load(f)
    notes = []
    for n in data["notes"]:
        at = n.get("at", n.get("t"))
        length = n.get("len", n.get("hold", 0))
        if n["lane"] not in (0, 1):
            raise ValueError("%s: a lane other than 0 or 1" % file)
        notes.append((round(at, 3), n["lane"], round(length or 0, 3)))
    return data["track"], sorted(notes)


def main():
    source = sys.argv[1] if len(sys.argv) > 1 else SOURCE
    out = ["-- The beat map of each instrument for the ether combat: { seconds, lane (0 top, 1 bottom), seconds held }.",
           "-- Written by tools/gen_ether_maps.py from the beat mapper's saves: don't edit.",
           "return {"]
    for song in SONGS:
        folder = os.path.join(source, song)
        with open(os.path.join(folder, "tracks.json"), encoding="utf-8") as f:
            files = json.load(f)["tracks"]
        out.append("\t%s = {" % song)
        for file in files:
            name, notes = track(folder, file)
            out.append('\t\t{ name = "%s", stem = "%s", notes = {' % (name, STEMS[name]))
            row = []
            for at, lane, length in notes:
                row.append("{%s,%d,%s}," % (("%.3f" % at), lane, ("%.3f" % length) if length else "0"))
                if len(row) == 6:
                    out.append("\t\t\t" + " ".join(row))
                    row = []
            if row:
                out.append("\t\t\t" + " ".join(row))
            out.append("\t\t} },")
            print("%s %s: %d notes" % (song, name, len(notes)))
        out.append("\t},")
    out.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")


if __name__ == "__main__":
    main()
