"""Finds the beat of every combat music track from its low end (kick and bass) and writes
game/stealth/battle/beatmaps.lua, which the rhythm combat (battle/beatclock.lua) reads. Standard library
only; the click tracks need ffmpeg.

    python game/stealth/tools/gen_beatmaps.py                  analyse, write, print what it found
    python game/stealth/tools/gen_beatmaps.py --clicks DIR     also an .m4a of each track with a click on
                                                               every hit of the pattern (high: downbeat)
    python game/stealth/tools/gen_beatmaps.py --plot DIR       also a picture of 20 s of each track

The downloaded tracks in game/assets/music are not in git; a track which is missing keeps the entry it
already has in beatmaps.lua. Only times are committed, never audio.

Only the low band votes (the track is low-passed first), so guitars and cymbals cannot move anything:
1. Onsets: how sharply the low band's level rises, measured against the loudest rises of the few seconds
   around, so quiet and loud sections weigh the same.
2. Tempo: the beat whose own lag and four-beat lag the onsets repeat at best.
3. Beats: one constant grid if the onsets stay on it through the whole track, else a tracker which
   follows the drift (Ellis, "Beat Tracking by Dynamic Programming", 2007).
4. Downbeat: the beat of four which carries the strongest low hits (Davies and Plumbley, EUSIPCO 2006,
   likewise let each of the four positions collect evidence over the whole track).
5. Pattern: the eighths of the bar which have a low hit, over five bars at a time, thinned to a playable
   density. Moves and enemy blows are placed on these.
"""
import array
import bisect
import math
import os
import re
import struct
import subprocess
import sys
import wave
import zlib
from concurrent.futures import ProcessPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
OUT = os.path.join(ROOT, "game/stealth/battle/beatmaps.lua")
# path -> tempo if it is known (the generated loops: beat 0 is the first sample, and a downbeat)
TRACKS = {
    "game/assets/music/battle.wav": None,
    "game/assets/music/boss.wav": None,
    "game/assets/music/boss_final.wav": None,
    "game/stealth/audio/music_battle.wav": 160,
    "game/stealth/audio/music_boss.wav": 140,
}
# For a track whose downbeat is heard elsewhere than found: path -> beats to move it later by (0 to 3)
DOWNBEAT_SHIFT = {}
CUTOFFS = (100, 150, 250)  # Hz; the one whose onsets repeat best is used
HOP = 0.01  # seconds between points of the envelope
CLOSEST = 0.36  # seconds: hits of the pattern are no closer than this


def load(path):
    """Mono floats at about 11 kHz, and that rate."""
    with wave.open(path, "rb") as f:
        rate, channels, width = f.getframerate(), f.getnchannels(), f.getsampwidth()
        assert width == 2, path + ": 16 bit only"
        data = array.array("h", f.readframes(f.getnframes()))
    if sys.byteorder == "big":
        data.byteswap()
    factor = max(1, round(rate / 11025))
    step = factor * channels
    scale = 1.0 / (32768.0 * step)
    parts = [data[i::step] for i in range(step)]
    return [sum(v) * scale for v in zip(*parts)], rate / factor, len(data) / channels / rate


def lowpass(samples, rate, cutoff):
    """Fourth order Butterworth, run forwards and backwards so that nothing is delayed."""
    w = 2 * math.pi * cutoff / rate
    alpha, cosine = math.sin(w) / (2 * 0.707), math.cos(w)
    a0 = 1 + alpha
    b0, a1, a2 = (1 - cosine) / 2 / a0, -2 * cosine / a0, (1 - alpha) / a0
    for _ in range(2):
        for _ in range(2):
            out = [0.0] * len(samples)
            x1 = x2 = y1 = y2 = 0.0
            for i, x in enumerate(samples):
                y = b0 * (x + 2 * x1 + x2) - a1 * y1 - a2 * y2
                x2, x1, y2, y1 = x1, x, y1, y
                out[i] = y
            samples = out
        samples = samples[::-1]
    return samples


def level(samples, rate):
    """RMS over 24 ms, every HOP."""
    total = [0.0]
    for v in samples:
        total.append(total[-1] + v * v)
    half, n = int(rate * 0.012), len(samples)
    out = []
    for i in range(int(n / rate / HOP)):
        centre = int(i * HOP * rate)
        a, b = max(0, centre - half), min(n, centre + half)
        out.append(math.sqrt(max(0.0, total[b] - total[a]) / max(1, b - a)))
    return out


def novelty(envelope):
    """Rises of the level (log), each against the loud rises within three seconds: 0 to 1.2."""
    top = sorted(envelope)[int(len(envelope) * 0.95)] or 1.0
    log = [math.log1p(20 * v / top) for v in envelope]
    rise = [0.0] * len(log)
    for i in range(3, len(log)):
        rise[i] = max(0.0, log[i] - min(log[i - 3:i]))
    block = 50
    peaks = [max(rise[i:i + block]) for i in range(0, len(rise), block)]
    typical = sorted(peaks)[len(peaks) // 2]
    out = []
    for i, v in enumerate(rise):
        k = i // block
        near = sorted(peaks[max(0, k - 6):k + 7])
        scale = max(near[int(len(near) * 0.8)], 0.5 * typical)
        out.append(min(v / scale, 1.2) if scale else 0.0)
    return out


def peaks_of(onset):
    """(seconds, strength) of every clear rise."""
    out = []
    gap = 11
    for i in range(1, len(onset) - 1):
        v = onset[i]
        if v > 0.35 and onset[i - 1] < v and v == max(onset[max(0, i - gap):i + gap + 1]):
            a, c = onset[i - 1], onset[i + 1]
            offset = 0.5 * (a - c) / (a - 2 * v + c) if a - 2 * v + c < 0 else 0.0
            out.append(((i + offset) * HOP, v))
    return out


def tempo(onset):
    """Beats per minute and how strongly the onsets repeat at its beat and bar."""
    n = len(onset)
    mean = sum(onset) / n
    z = [v - mean for v in onset]
    power = sum(v * v for v in z) / n
    longest = int(4 * 60 / 80 / HOP) + 3
    ac = [sum(p * q for p, q in zip(z, z[lag:])) / (n - lag) / power for lag in range(longest)]
    best = None
    for k in range(int((190 - 80) / 0.25) + 1):
        bpm = 80 + k * 0.25
        beat = 60 / bpm / HOP
        value = at(ac, beat) + at(ac, 4 * beat)
        value *= math.exp(-0.5 * (math.log2(bpm / 135.0) / 0.7) ** 2)
        if best is None or value > best[1]:
            best = (bpm, value)
    return best


def at(envelope, position):
    i = int(position)
    if i < 0 or i + 1 >= len(envelope):
        return 0.0
    return envelope[i] + (envelope[i + 1] - envelope[i]) * (position - i)


def constant_grid(onset, peaks, bpm, duration):
    """The one grid near bpm which the onsets sit on best, as (period, phase) in seconds, and the share of
    12 second stretches in which they stay within 30 ms of it."""
    def folded(bar):
        slots, count = [0.0] * 96, [0] * 96
        for i, v in enumerate(onset):
            k = int(i * HOP / bar % 1 * 96)
            slots[k] += v
            count[k] += 1
        mean = [s / max(1, c) for s, c in zip(slots, count)]
        average = sum(mean) / 96
        return sum((m - average) ** 2 for m in mean)

    bar = max((240 / bpm * (1 + k * 0.0001) for k in range(-100, 101)), key=folded)
    period = bar / 4

    def offsets(a, b, phase):
        out = []
        for t, v in peaks:
            d = (t - phase + period / 2) % period - period / 2
            if a <= t < b and abs(d) < 0.06:
                out.append((d, v))
        return out

    phase = max((k * 0.005 for k in range(int(period / 0.005))),
                key=lambda p: sum(v for _, v in offsets(0, duration, p)))
    for _ in range(3):
        near = offsets(0, duration, phase)
        phase += sum(d * v for d, v in near) / sum(v for _, v in near)
    good = windows = 0
    a = 0.0
    while a < duration - 6:
        near = sorted(d for d, _ in offsets(a, a + 12, phase))
        if len(near) >= 6:
            windows += 1
            good += abs(near[len(near) // 2]) <= 0.025
        a += 12
    return period, phase % period, good / max(1, windows)


def strength_at(peaks, times, t, reach=0.05):
    """The strongest onset within reach of t: (seconds, strength), or (t, 0)."""
    best = (t, 0.0)
    for j in range(bisect.bisect_left(times, t - reach), bisect.bisect_right(times, t + reach)):
        if peaks[j][1] > best[1]:
            best = peaks[j]
    return best


def accents(beats, peaks):
    """Mean low onset strength of each of the four positions, and the share of 8 bar stretches whose
    strongest position is the strongest of the whole."""
    times = [t for t, _ in peaks]
    values = [strength_at(peaks, times, t)[1] for t in beats]
    profile = [sum(values[i::4]) / max(1, len(values[i::4])) for i in range(4)]
    best = profile.index(max(profile))
    agree = [max(range(4), key=lambda k: sum(values[a + k:a + 32:4])) == best
             for a in range(0, len(values) - 31, 32)]
    return profile, sum(agree) / max(1, len(agree))


def pattern(beats, peaks, downbeat, duration):
    """Times of the low hits to play on: per bar, the eighths which have a hit in it and its neighbours,
    strongest first, no two closer than CLOSEST. Returns (hits, share of them on an onset heard there)."""
    times = [t for t, _ in peaks]
    ends = beats + [duration + beats[0]]
    bars = []
    for first in range(downbeat - 4, len(beats), 4):
        slots = []
        for s in range(8):
            i = first + s // 2
            if 0 <= i < len(beats):
                slots.append(ends[i] + (ends[i + 1] - ends[i]) * 0.5 * (s % 2))
            else:
                slots.append(None)
        bars.append(slots)
    heard = [[strength_at(peaks, times, t) if t is not None else None for t in bar] for bar in bars]
    hits = []
    real = 0
    for b, bar in enumerate(bars):
        near = heard[max(0, b - 2):b + 3]
        score = []
        for s in range(8):
            found = [h[s][1] for h in near if h[s]]
            own = heard[b][s][1] if heard[b][s] else 0.0
            score.append(0.5 * (sum(found) / max(1, len(found)) + own))
        chosen = []
        for s in sorted(range(8), key=lambda s: -score[s]):
            if score[s] < 0.2 or bar[s] is None:
                continue
            t = heard[b][s][0] if heard[b][s][1] else bar[s]
            if all(abs(t - u) >= CLOSEST for u, _ in chosen) and (not hits or t - hits[-1] >= CLOSEST):
                chosen.append((t, heard[b][s][1] > 0))
        # a stretch without low hits still has to be playable: the first and third beat
        if not chosen:
            chosen = [(bar[s], False) for s in (0, 4)
                      if bar[s] is not None and (not hits or bar[s] - hits[-1] >= CLOSEST)]
        for t, on in sorted(chosen):
            if 0 <= t < duration - 0.001:
                hits.append(t)
                real += on
    return hits, real / max(1, len(hits))


def track_beats(envelope, period):
    """Beat frames which follow the music: the chain of strong onsets about a period apart which collects
    the most (Ellis's dynamic programming), then each beat put on a straight line fitted to its
    neighbours. Takes up a tempo which creeps, as these tracks' does."""
    n = len(envelope)
    low, high = int(period * 0.85), int(period * 1.15) + 1
    penalty = [60.0 * math.log(gap / period) ** 2 for gap in range(low, high)]
    score, back = [0.0] * n, [-1] * n
    for t in range(n):
        best, source = 0.0, -1
        for gap in range(low, min(high, t + 1)):
            value = score[t - gap] - penalty[gap - low]
            if value > best:
                best, source = value, t - gap
        score[t], back[t] = envelope[t] + best, source
    t = max(range(max(0, n - high), n), key=score.__getitem__)
    chain = []
    while t >= 0:
        chain.append(t)
        t = back[t]
    chain.reverse()
    # to sub-frame: the top of the parabola through the peak
    beats, weights = [], []
    for t in chain:
        offset = 0.0
        if 0 < t < n - 1:
            a, b, c = envelope[t - 1], envelope[t], envelope[t + 1]
            if b >= a and b >= c and a - 2 * b + c < 0:
                offset = 0.5 * (a - c) / (a - 2 * b + c)
        beats.append(t + offset)
        weights.append(envelope[t] ** 2 + 0.02)
    smooth = []
    for i in range(len(beats)):
        near = range(max(0, i - 10), min(len(beats), i + 11))
        total = sum(weights[j] for j in near)
        x = sum(weights[j] * j for j in near) / total
        y = sum(weights[j] * beats[j] for j in near) / total
        spread = sum(weights[j] * (j - x) ** 2 for j in near)
        slope = sum(weights[j] * (j - x) * (beats[j] - y) for j in near) / spread if spread else period
        smooth.append(y + slope * (i - x))
    # back to the start and on to the end, at the tempo found there
    step = (smooth[8] - smooth[0]) / 8
    while smooth[0] - step >= -2:
        smooth.insert(0, smooth[0] - step)
    step = (smooth[-1] - smooth[-9]) / 8
    while smooth[-1] + step < n:
        smooth.append(smooth[-1] + step)
    return smooth


def local_tempo(beats):
    """Slowest and fastest tempo over any 16 beats."""
    found = [960.0 / (b - a) for a, b in zip(beats, beats[16:])]
    return min(found), max(found)


def click_track(path, hits, downbeats, target):
    with wave.open(path, "rb") as f:
        params, rate, channels = f.getparams(), f.getframerate(), f.getnchannels()
        data = array.array("h", f.readframes(f.getnframes()))
    for i in range(len(data)):
        data[i] = data[i] >> 1
    for t in hits:
        pitch = 2200 if any(abs(t - d) < 0.08 for d in downbeats) else 1000
        start = int(t * rate)
        for k in range(int(0.03 * rate)):
            value = int(15000 * math.sin(2 * math.pi * pitch * k / rate) * (1 - k / (0.03 * rate)))
            for c in range(channels):
                j = (start + k) * channels + c
                if 0 <= j < len(data):
                    data[j] = max(-32768, min(32767, data[j] + value))
    temporary = target + ".wav"
    with wave.open(temporary, "wb") as f:
        f.setparams(params)
        f.writeframes(data.tobytes())
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", temporary, "-b:a", "128k", target], check=True)
    os.remove(temporary)


def plot(path, start, envelope, onset, peaks, beats, downbeat, hits, title, target):
    """20 s from start: waveform, low-passed level and its rises; grey lines are beats, red ones
    downbeats, green dots the onsets found, orange marks the pattern."""
    with wave.open(path, "rb") as f:
        rate, channels = f.getframerate(), f.getnchannels()
        f.setpos(int(start * rate))
        data = array.array("h", f.readframes(int(20 * rate)))
    width, height = 2000, 620
    image = bytearray(b"\xff" * width * height * 3)

    def box(x0, y0, x1, y1, colour):
        x0, x1 = max(0, int(x0)), min(width, int(x1))
        for y in range(max(0, int(y0)), min(height, int(y1))):
            image[(y * width + x0) * 3:(y * width + x1) * 3] = bytes(colour) * max(0, x1 - x0)

    def x_of(t):
        return (t - start) / 20 * width

    for i, t in enumerate(beats):
        if start <= t < start + 20:
            bar = (i - downbeat) % 4 == 0
            box(x_of(t) - (1 if bar else 0), 30, x_of(t) + (2 if bar else 1), 580,
                (220, 30, 30) if bar else (185, 185, 185))
    step = len(data) // width
    for x in range(width):
        part = data[x * step:(x + 1) * step] or [0]
        box(x, 120 - max(part) / 32768 * 85, x + 1, 121 - min(part) / 32768 * 85, (70, 90, 160))
    top = max(envelope[int(start / HOP):int((start + 20) / HOP)]) or 1
    for x in range(width):
        i = min(len(envelope) - 1, int((start + x * 20 / width) / HOP))
        box(x, 370 - envelope[i] / top * 150, x + 1, 370, (40, 40, 40))
        box(x, 530 - onset[i] / 1.2 * 130, x + 1, 530, (20, 110, 190))
    for t, v in peaks:
        if start <= t < start + 20:
            y = 530 - v / 1.2 * 130
            box(x_of(t) - 4, y - 8, x_of(t) + 4, y, (20, 160, 60))
    for t in hits:
        if start <= t < start + 20:
            box(x_of(t) - 5, 545, x_of(t) + 5, 575, (240, 140, 0))

    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

    rows = b"".join(b"\0" + bytes(image[y * width * 3:(y + 1) * width * 3]) for y in range(height))
    with open(target, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
    labels = [(8, 8, "%s, %d to %d s" % (title, start, start + 20)), (8, 34, "waveform"),
              (8, 196, "low-passed level"), (8, 380, "onsets (green\\: peaks)"), (8, 590,
              "orange = hits played; red line = downbeat, grey = beat")]
    draw = ",".join("drawtext=fontfile='C\\:/Windows/Fonts/arial.ttf':text='%s':x=%d:y=%d:fontsize=20:"
                    "box=1:boxcolor=white@0.8" % (text.replace(",", "\\,"), x, y) for x, y, text in labels)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", target, "-vf", draw, "-frames:v", "1",
                    "-update", "1", target + ".png"], check=True)
    os.replace(target + ".png", target)


def analyse(job):
    path, known, clicks, plots = job
    full = os.path.join(ROOT, path)
    samples, rate, duration = load(full)
    tried = []
    for cutoff in CUTOFFS:
        envelope = level(lowpass(samples, rate, cutoff), rate)
        onset = novelty(envelope)
        bpm, repeats = tempo(onset)
        tried.append((repeats, cutoff, bpm, envelope, onset))
    repeats, cutoff, bpm, envelope, onset = max(tried, key=lambda t: t[0])
    peaks = peaks_of(onset)
    steady = None
    if known:
        bpm = known
        beats = [k * 60.0 / known for k in range(int(duration * known / 60.0 - 0.01) + 1)]
        # their kicks start high and reach the low band late: the exact grid says by how much
        eighth = 30.0 / known
        late = sorted((t + eighth / 2) % eighth - eighth / 2 for t, _ in peaks)[len(peaks) // 2]
        peaks = [(t - late, v) for t, v in peaks]
    else:
        period, phase, steady = constant_grid(onset, peaks, bpm, duration)
        if steady >= 0.85:
            beats = [phase + k * period for k in range(int((duration - phase) / period - 0.01) + 1)]
        else:
            frames = track_beats(onset, 60 / bpm / HOP)
            beats = [max(0.0, f * HOP) for f in frames if -0.02 <= f * HOP < duration - 0.001]
    gaps = sorted(b - a for a, b in zip(beats, beats[1:]))
    beat = gaps[len(gaps) // 2]
    # The loop: the gap from the last beat round to the first should be about a beat
    while len(beats) > 2 and duration - beats[-1] + beats[0] < 0.6 * beat:
        beats.pop()
    profile, agree = accents(beats, peaks)
    order = sorted(range(4), key=lambda k: -profile[k])
    found = 0 if known else order[0]
    downbeat = (found + DOWNBEAT_SHIFT.get(path, 0)) % 4
    hits, real = pattern(beats, peaks, downbeat, duration)
    stats = {
        "cutoff": cutoff, "repeats": repeats, "steady": steady, "profile": profile, "agree": agree,
        "confidence": 1 - profile[order[1]] / profile[order[0]], "bpm": 60.0 / beat,
        "tried": [(t[1], t[2], round(t[0], 2)) for t in tried], "range": local_tempo(beats),
        "loop_gap": (duration - beats[-1] + beats[0]) / beat, "real": real,
    }
    name = os.path.splitext(os.path.basename(path))[0]
    if clicks:
        click_track(full, hits, beats[downbeat::4], os.path.join(clicks, name + "_clicks.m4a"))
        # not sure of the downbeat: the next most likely one, to choose by ear
        if not known and stats["confidence"] < 0.15:
            other = order[1]
            click_track(full, pattern(beats, peaks, other, duration)[0], beats[other::4],
                        os.path.join(clicks, "%s_clicks_downbeat_plus%d.m4a" % (name, (other - downbeat) % 4)))
    if plots:
        plot(full, 40 if duration > 60 else 0, envelope, onset, peaks, beats, downbeat, hits,
             "%s  %.2f BPM  low-pass %d Hz" % (name, 60 / beat, cutoff), os.path.join(plots, name + ".png"))
    return path, {"duration": duration, "bpm": 60.0 / beat, "downbeat": downbeat + 1, "beats": beats,
                  "hits": hits}, stats


def numbers(values):
    text = ["%.3f" % v for v in values]
    return ["\t\t\t" + ", ".join(text[i:i + 14]) + "," for i in range(0, len(text), 14)]


def entry(path, track):
    return "\n".join(['\t["%s"] = {' % path,
                      "\t\tbpm = %.3f, duration = %.4f, downbeat = %d," % (
                          track["bpm"], track["duration"], track["downbeat"]),
                      "\t\tbeats = {"] + numbers(track["beats"]) + ["\t\t},", "\t\thits = {"]
                     + numbers(track["hits"]) + ["\t\t},", "\t},"])


def folder(flag):
    if flag not in sys.argv:
        return None
    out = os.path.abspath(sys.argv[sys.argv.index(flag) + 1])
    os.makedirs(out, exist_ok=True)
    return out


def main():
    clicks, plots = folder("--clicks"), folder("--plot")
    old = {}
    if os.path.exists(OUT):
        text = open(OUT, encoding="utf-8").read()
        old = {m.group(1): m.group(0) for m in re.finditer(r'\t\["([^"]+)"\] = \{.*?\n\t\},', text, re.S)}
    jobs = [(path, known, clicks, plots) for path, known in TRACKS.items() if os.path.exists(os.path.join(ROOT, path))]
    with ProcessPoolExecutor() as pool:
        for path, track, s in pool.map(analyse, jobs):
            old[path] = entry(path, track)
            print("%s: low-pass %d Hz (tried (cutoff, BPM, repeat score) %s)" % (path, s["cutoff"], s["tried"]))
            print("    %.2f BPM, %d beats, %.1f to %.1f over 16 beats, loop gap %.2f beats, constant grid held"
                  " in %s of stretches" % (s["bpm"], len(track["beats"]), s["range"][0], s["range"][1],
                                          s["loop_gap"], "-" if s["steady"] is None else "%d%%" % (s["steady"] * 100)))
            print("    accent of beats 0..3: %s; downbeat = beat %d, %d%% clear of the next, agreed by %d%% of"
                  " 8 bar stretches" % (" ".join("%.2f" % v for v in s["profile"]), track["downbeat"] - 1,
                                        s["confidence"] * 100, s["agree"] * 100))
            print("    %d hits (%.2f a second), %d%% on an onset heard there" % (
                len(track["hits"]), len(track["hits"]) / track["duration"], s["real"] * 100))
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("-- Beat times and the low-band hit pattern (seconds) of the combat tracks, by path.\n"
                "-- Written by tools/gen_beatmaps.py.\n"
                "return {\n" + "\n".join(old[k] for k in sorted(old)) + "\n}\n")
    print("wrote " + OUT)


if __name__ == "__main__":
    main()
