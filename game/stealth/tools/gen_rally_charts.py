"""Writes battle/rally_charts.lua: what the rally combat's enemy plays, timings only (battle/rally_rules.lua).

For every two bar turn of the song: which instrument stands out, its notes (one where the pitch changes or it is
struck, on one of four lines by pitch, and up to two drum hits), the drum hits of the saved beat map, and every
instrument on its own. Read from the song's Demucs stems (game/assets/music/stems/<song>/, local only), its
beat map (battle/beatmaps.lua) and the beat mapper's drum save, by default
Documents/TheRaid-stems/beatmaps/<song>/Drums.json. No audio is kept. Charted: the patrols' song and the two
bosses' (SONGS).

Needs numpy and soundfile:
  python game/stealth/tools/gen_rally_charts.py [stems folder] [beat mapper folder]
(both hold one folder to a song; by default game/assets/music/stems and Documents/TheRaid-stems/beatmaps)
"""
import json
import os
import re
import sys

import numpy as np
import soundfile as sf

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "battle", "rally_charts.lua")
SONGS = ("battle", "boss", "boss_final")
SR, HOP, N = 22050, 256, 2048
# a stem -> the instrument's name in the game, and how much it counts when a turn's lead is picked
STEMS = {"guitar": ("guitar", 2.0), "other": ("synth", 1.4), "vocals": ("choir", 1.2), "piano": ("piano", 1.0),
         "bass": ("bass", 0.35), "drums": ("drums", 0.3)}
F0 = 55 * 2 ** (np.arange(0, 12 * 4.5 * 4) / 48)


def beat_map(song):
    with open(os.path.join(HERE, "..", "battle", "beatmaps.lua"), encoding="utf-8") as f:
        lua = f.read()
    sec = lua[lua.index('["game/assets/music/%s.wav"]' % song):]
    first = int(re.search(r"downbeat = (\d+)", sec)[1]) % 4
    duration = float(re.search(r"duration = ([\d.]+)", sec)[1])
    beats = [float(x) for x in re.findall(r"[\d.]+", re.search(r"beats = \{(.*?)\}", sec, re.S)[1])]
    return beats, first, duration


def load(folder, name):
    x, sr = sf.read(os.path.join(folder, name + ".wav"), always_2d=True)
    x = x.mean(1)
    return np.interp(np.arange(0, len(x), sr / SR), np.arange(len(x)), x)


def analyse(x):
    pad = np.pad(x, (N // 2, N))
    frames = np.lib.stride_tricks.sliding_window_view(pad, N)[::HOP][:len(x) // HOP]
    flux, rms = [], []
    prev = None
    for i in range(0, len(frames), 2000):
        m = np.log1p(20 * np.abs(np.fft.rfft(frames[i:i + 2000] * np.hanning(N), axis=1)))
        d = np.diff(m, axis=0, prepend=m[:1] if prev is None else prev)
        prev = m[-1:]
        flux.append(np.maximum(d, 0).sum(1))
        rms.append(np.sqrt((frames[i:i + 2000][:, N // 2 - 256:N // 2 + 256] ** 2).mean(1)))
    return np.concatenate(flux), np.concatenate(rms)


def onsets(flux, rms):
    loud = np.percentile(rms, 95)
    w = int(0.5 * SR / HOP)
    out, last = [], -1e9
    for i in range(3, len(flux) - 8):
        if flux[i] < flux[i - 3:i + 4].max():
            continue
        around = flux[max(0, i - w):i + w]
        if flux[i] < np.median(around) * 1.5 + 0.25 * around.std():
            continue
        level = rms[i:i + 8].max()
        t = i * HOP / SR
        if level < 0.18 * loud or t - last < 0.13:
            continue
        out.append((t, float(level / loud), float(flux[i] / (np.median(around) + 1))))
        last = t
    return out


def pitch(x, t, end):
    a = int((t + 0.02) * SR)
    seg = x[a:a + max(1024, min(int(0.16 * SR), int((end - t) * SR)))]
    spec = np.abs(np.fft.rfft(seg * np.hanning(len(seg)), 16384))
    freqs = np.fft.rfftfreq(16384, 1 / SR)
    score = sum(np.interp(F0 * h, freqs, spec) * 0.8 ** (h - 1) for h in range(1, 6))
    return float(69 + 12 * np.log2(F0[score.argmax()] / 440))


def changes(x, rms, flux_onsets):
    """Note starts: where the pitch moves to another note, and where a note is struck again."""
    loud = np.percentile(rms, 95)
    step = 0.023
    size = 2048
    times = np.arange(0, len(x) / SR - 0.2, step)
    win = np.hanning(size)
    harm = [np.clip(F0 * h * 8192 / SR, 0, 4095) for h in range(1, 6)]
    midi = np.full(len(times), np.nan)
    for i, t in enumerate(times):
        a = int(t * SR)
        level = np.sqrt((x[a:a + size] ** 2).mean())
        if level < 0.16 * loud:
            continue
        spec = np.abs(np.fft.rfft(x[a:a + size] * win, 8192))
        bins = np.arange(len(spec))
        score = sum(np.interp(h, bins, spec) * 0.75 ** k for k, h in enumerate(harm))
        midi[i] = 69 + 12 * np.log2(F0[score.argmax()] / 440)
    smooth = np.array([np.nanmedian(midi[max(0, i - 2):i + 3]) if not np.isnan(midi[i]) else np.nan
                       for i in range(len(midi))])
    out, i = [], 0
    current = np.nan
    while i < len(smooth) - 4:
        m = smooth[i]
        if np.isnan(m):
            current = np.nan
        elif (np.isnan(current) or abs(m - current) > 0.75) and np.all(np.abs(smooth[i:i + 4] - m) < 0.6):
            t = float(times[i]) + size / SR / 2
            a = int(t * SR)
            out.append((t, float(np.sqrt((x[a:a + size] ** 2).mean()) / loud), 2.0))
            current = m
        i += 1
    merged = []
    for o in sorted(flux_onsets + out):
        if not merged or o[0] - merged[-1][0] >= 0.13:
            merged.append(o)
    return merged


def groups_of(midi):
    groups = []
    for m in sorted(midi):
        if not groups or m - groups[-1][-1] > 0.75:
            groups.append([m])
        else:
            groups[-1].append(m)
    return groups


def pitched(x, here, stop):
    return [pitch(x, o[0], here[i + 1][0] if i + 1 < len(here) else stop) for i, o in enumerate(here)]


def chart(song, folder, drum_save):
    beats, first, duration = beat_map(song)
    turns = [(beats[i], beats[i + 8]) for i in range(first, len(beats) - 8, 8)]
    data = {}
    for f in STEMS:
        x = load(folder, f)
        flux, rms = analyse(x)
        ons = onsets(flux, rms)
        data[f] = (x, rms, ons if f == "drums" else changes(x, rms, ons))
    mix_loud = np.percentile(sum(d[1] ** 2 for d in data.values()) ** 0.5, 90)

    def share(rms, start, stop):
        return np.sqrt((rms[int(start * SR / HOP):int(stop * SR / HOP)] ** 2).mean()) / mix_loud

    leads = []
    for start, stop in turns:
        best, score = None, 0
        for f, (name, weight) in STEMS.items():
            if f == "drums":
                continue
            x, rms, ons = data[f]
            here = [o for o in ons if start - 0.03 <= o[0] < stop - 0.12]
            loud = share(rms, start, stop)
            if len(here) < 3 or loud < 0.09:
                continue
            s = weight * loud * min(len(here), 12) ** 0.5
            if s > score:
                best, score = (f, name, here), s
        notes = []
        if best:
            f, name, here = best
            midi = pitched(data[f][0], here, stop)
            groups = groups_of(midi)
            level = {}
            for g, members in enumerate(groups):
                l = 1 if len(groups) == 1 else round(g * min(3, len(groups) - 1) / (len(groups) - 1))
                if len(groups) == 2:
                    l = 1 + g
                if len(groups) == 3:
                    l = (0, 1, 3)[g]
                for m in members:
                    level[m] = l
            notes = [{"t": round(o[0], 3), "v": level[m], "s": round(o[1] * o[2], 2)} for o, m in zip(here, midi)]
        else:
            name = "drums"
        hits = [o for o in data["drums"][2] if start - 0.03 <= o[0] < stop - 0.12 and o[1] > 0.5
                and all(abs(o[0] - n["t"]) > 0.28 for n in notes)]
        for o in sorted(hits, key=lambda o: -o[1] * o[2])[:2 if notes else 4]:
            if all(abs(o[0] - n["t"]) > 0.28 for n in notes):
                notes.append({"t": round(o[0], 3), "v": 4, "s": round(o[1] * o[2], 2)})
        leads.append({"start": round(start, 3), "lead": name, "notes": sorted(notes, key=lambda n: n["t"])})

    parts = {}  # every instrument on its own, placed by pitch turn by turn
    for f, (name, _) in STEMS.items():
        if f == "drums":
            continue
        x, rms, ons = data[f]
        out = []
        for start, stop in turns:
            here = [o for o in ons if start - 0.03 <= o[0] < stop - 0.12]
            if not here or share(rms, start, stop) < 0.06:
                continue
            midi = pitched(x, here, stop)
            groups = groups_of(midi)
            level = {m: (1 if len(groups) == 1 else round(g * 3 / (len(groups) - 1)))
                     for g, ms in enumerate(groups) for m in ms}
            out += [(round(o[0], 3), level[m]) for o, m in zip(here, midi)]
        parts[name] = out

    # the adjustments of the demo's builder: the tune is thinned (no closer than 0.2 s, at most nine a turn, the
    # weakest first), and the drums are the saved map's hits, at most four every other turn
    with open(drum_save, encoding="utf-8") as f:
        drums = json.load(f)["notes"]
    tune, hits = [], []
    for k, turn in enumerate(leads):
        start, stop = turn["start"], beats[first + 8 * (k + 1)]
        notes = turn["notes"]
        for n in sorted(notes, key=lambda n: n["s"]):
            i = notes.index(n)
            near = (i and n["t"] - notes[i - 1]["t"] < 0.2) or (i + 1 < len(notes) and notes[i + 1]["t"] - n["t"] < 0.2)
            if near or len(notes) > 9:
                notes.remove(n)
        if k % 2:
            continue
        tune += [(n["t"], 0 if n["v"] == 4 else n["v"]) for n in notes]
        here = []
        for n in drums:  # one per beat and a half at the closest
            if start - 0.03 <= n["at"] < stop - 0.3 and len(here) < 4 and (not here or n["at"] - here[-1][0] >= 0.6):
                here.append((round(n["at"], 3), 3 if n["lane"] == 0 else 0))
        hits += here
    parts["tune"], parts["drums"] = tune, hits
    return beats, first, duration, [t["lead"] for t in leads], parts


def rows(values, per, form):
    return ["\t\t\t" + " ".join(form % v for v in values[i:i + per]) for i in range(0, len(values), per)]


def main():
    # stems the game itself does not carry are taken from the mapper's own folder
    music = os.path.join(HERE, "..", "..", "assets", "music", "stems")
    mapper = os.path.join(os.path.expanduser("~"), "Documents", "TheRaid-stems")
    saves = sys.argv[2] if len(sys.argv) > 2 else os.path.join(mapper, "beatmaps")
    out = ["-- What the rally combat's enemies play. Written by tools/gen_rally_charts.py: don't edit.",
           "-- Times are seconds of the song. parts: { time, line (0 down, 1 left, 2 right, 3 up) } of each",
           "-- instrument, the tune (the leading one of each turn) and the drums. lead: who leads each turn.",
           "return {"]
    for song in SONGS:
        if len(sys.argv) > 1:
            folder = os.path.join(sys.argv[1], song)
        else:
            folder = os.path.join(music, song)
            if not os.path.isfile(os.path.join(folder, "drums.wav")):
                folder = os.path.join(mapper, "stems", "htdemucs_6s", song)
        beats, first, duration, leads, parts = chart(song, folder, os.path.join(saves, song, "Drums.json"))
        out += ["\t%s = {" % song,
                "\t\tduration = %.4f, first = %d," % (duration, first),
                "\t\tbeats = {"]
        out += rows(beats, 16, "%.3f,")
        out += ["\t\t},", "\t\tlead = {"]
        out += rows(leads, 10, '"%s",')
        out += ["\t\t},", "\t\tparts = {"]
        for name in sorted(parts):
            out.append("\t\t\t%s = {" % name)
            out += ["\t" + r for r in rows(parts[name], 8, "{%.3f,%d},")]
            out.append("\t\t\t},")
            print("%s %s: %d notes" % (song, name, len(parts[name])))
        out += ["\t\t},", "\t},"]
    out.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")


if __name__ == "__main__":
    main()
