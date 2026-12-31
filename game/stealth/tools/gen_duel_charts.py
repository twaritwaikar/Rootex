"""Writes battle/duel_charts.lua: the two-bar slices of each duel track and the notes of each, per instrument.

Needs the stems (game/assets/music/stems/<track>/<instrument>.wav, from `demucs -n htdemucs_6s <track>.wav`)
and numpy. Only times are written, no audio. Run from anywhere:
    <python with numpy> game/stealth/tools/gen_duel_charts.py

A note is where an instrument's loudness rises, on a half-beat: its key says on or off the beat, and it is
held where the instrument goes on sounding. At most MOST a bar and never three half-beats in a row.
"""
import os
import re
import wave

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
STEMS = os.path.join(ROOT, "game", "assets", "music", "stems")
BEATMAPS = os.path.join(HERE, "..", "battle", "beatmaps.lua")
OUT = os.path.join(HERE, "..", "battle", "duel_charts.lua")

LAYERS = ["drums", "bass", "guitar", "piano", "other", "vocals"]
CHARTED = ["drums", "bass", "guitar", "other", "vocals"]
MOST = 6  # notes a bar
# Per track: how many notes a slice should have (the second is the denser fight's), and how many slices
TRACKS = {"boss": {"notes": 8, "slices": 3}, "boss_final": {"notes": 11, "slices": 3}}
# The plain backing under the choosing: this slice of this instrument
BED = ("bass", 3)
# (featured, rest) gains the fight plays a slice at; battle/duel_data.lua has the same
FEATURED, REST = 0.8, 0.6


def beats_of(track):
    text = open(BEATMAPS, encoding="utf-8").read()
    body = text[text.index('["game/assets/music/%s.wav"]' % track):]
    i = body.index("beats = {") + 9
    beats = np.array([float(x) for x in re.findall(r"[\d.]+", body[i:body.index("}", i)])])
    return beats, (int(re.search(r"downbeat = (\d+)", body)[1]) - 1) % 4


def load(track, name):
    with wave.open(os.path.join(STEMS, track, name + ".wav")) as f:
        rate, channels = f.getframerate(), f.getnchannels()
        data = np.frombuffer(f.readframes(f.getnframes()), np.int16).reshape(-1, channels)
    return data.astype(np.float32) / 32768, rate


class Track:
    def __init__(self, name):
        beats, first = beats_of(name)
        # half-beats from the first downbeat
        self.grid = np.interp(np.arange(first, len(beats) - 1, 0.5), np.arange(len(beats)), beats)
        self.bars = (len(self.grid) - 1) // 8
        self.stems = {}
        for layer in LAYERS:
            self.stems[layer], self.rate = load(name, layer)
        self.charts = {layer: self.cells(self.stems[layer].mean(1)) for layer in CHARTED}

    def cells(self, x):
        """Per half-beat: (strength of the onset, seconds it keeps sounding)."""
        hop = self.rate // 200
        env = np.sqrt(np.convolve((x[:len(x) // hop * hop].reshape(-1, hop) ** 2).mean(1), np.ones(4) / 4, "same"))
        loud = np.percentile(env, 90)
        rise = np.maximum(env - np.roll(env, 6), 0)
        cells = []
        for k in range(len(self.grid) - 1):
            c = int(self.grid[k] * 200)
            strength = rise[max(0, c - 12):c + 13].max() / (loud + 1e-9)
            on = env[c:c + 20].max()
            j = c + 8
            while j < len(env) - 1 and env[j] > 0.55 * on:
                j += 1
            cells.append((float(strength) if on > 0.25 * loud else 0.0, (j - c) / 200))
        return cells

    def phrase(self, layer, bar):
        """Notes of 2 bars: [half-beat from the start, key, hold in half-beats]."""
        cells, out, busy = self.charts[layer], [], -1
        for h in range(16):
            k = bar * 8 + h
            if k >= len(cells):
                break
            strength, length = cells[k]
            if h <= busy or strength <= 0.25:
                continue
            halves = int(length / (self.grid[k + 1] - self.grid[k]))
            hold = min(halves, 6) if layer != "drums" and halves >= 3 else 0
            out.append([h, "S" if h % 2 == 0 else "W", hold, strength])
            busy = h + hold
        for b in (0, 8):
            inbar = sorted((o for o in out if b <= o[0] < b + 8), key=lambda o: -(o[3] + (0.3 if o[0] % 2 == 0 else 0)))
            for o in inbar[MOST:]:
                out.remove(o)
        for o in list(out):
            have = {p[0] for p in out}
            if o[0] - 1 in have and o[0] - 2 in have:
                out.remove(o)
        return [o[:3] for o in out]

    def pick(self, layer, wanted, count):
        """The bars nearest `wanted` notes, the strongest of those first, apart from each other."""
        ranked = sorted(range(self.bars - 1), key=lambda b: (abs(len(self.phrase(layer, b)) - wanted),
                        -sum(self.charts[layer][b * 8 + h][0] for h in range(16))))
        picked = []
        for b in ranked:
            if all(abs(b - p) >= 4 for p in picked) and len(self.phrase(layer, b)) >= 4:
                picked.append(b)
            if len(picked) == count:
                break
        return picked

    def times(self, b):
        return float(self.grid[b * 8]), float(self.grid[b * 8 + 16])

    def notes(self, layer, b):
        grid, a = self.grid, self.grid[b * 8]
        out = []
        for h, key, hold in self.phrase(layer, b):
            at = grid[b * 8 + h]
            length = grid[min(b * 8 + h + hold, len(grid) - 1)] - at if hold else 0
            out.append((float(at - a), key, float(length)))
        return out

    def peak(self, layer, b):
        """The loudest sample the fight can make of this slice."""
        a, z = self.times(b)
        i, j = int(a * self.rate), int(z * self.rate)
        part = self.stems[layer][i:j]
        rest = sum(self.stems[m][i:j] for m in LAYERS if m != layer)
        return float(np.abs(FEATURED * part + REST * rest).max())


def main():
    out = ["-- Written by tools/gen_duel_charts.py; don't edit. Times are seconds: a slice's `from` in the track,",
           "-- a note's from the start of its slice, and how long it is held. peak: the loudest sample of any slice at",
           "-- the fight's gains, which battle/duel_view.lua keeps under full scale.",
           "return {"]
    for name, spec in TRACKS.items():
        if not os.path.exists(os.path.join(STEMS, name, "drums.wav")):
            raise SystemExit("no stems in " + os.path.join(STEMS, name))
        track = Track(name)
        picks = {layer: track.pick(layer, spec["notes"], spec["slices"]) for layer in CHARTED}
        peak = max(track.peak(layer, b) for layer in CHARTED for b in picks[layer])
        out.append("\t%s = {" % name)
        out.append('\t\tlayers = { %s },' % ", ".join('"%s"' % n for n in LAYERS))
        out.append('\t\tbed = { part = "%s", index = %d },' % BED)
        out.append("\t\tpeak = %.3f," % peak)
        out.append("\t\tparts = {")
        for layer in CHARTED:
            out.append("\t\t\t%s = {" % layer)
            for b in picks[layer]:
                a, z = track.times(b)
                notes = track.notes(layer, b)
                out.append("\t\t\t\t{ from = %.4f, len = %.4f, notes = { %s } }," % (a, z - a, ", ".join(
                    '{ %.3f, "%s", %.3f }' % n for n in notes)))
                print(name, layer, "at %3.0fs" % a, len(notes), "notes,", sum(n[2] > 0 for n in notes), "held")
            out.append("\t\t\t},")
        out.append("\t\t},")
        out.append("\t},")
        print(name, "peak %.3f" % peak)
    out.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")


if __name__ == "__main__":
    main()
