"""Finds the beat of every combat music track and the drums on it, and writes
game/stealth/battle/beatmaps.lua, which the rhythm combat (battle/beatclock.lua) reads. Standard library
only; the click tracks and pictures need ffmpeg.

    python game/stealth/tools/gen_beatmaps.py                  analyse, write, print what it found
    python game/stealth/tools/gen_beatmaps.py --clicks DIR     also an .m4a of each track with a click on
                                                               every hit, a sound for each band
    python game/stealth/tools/gen_beatmaps.py --plot DIR       also a picture of 20 s of each track

The downloaded tracks in game/assets/music are not in git; a track which is missing keeps the entry it
already has in beatmaps.lua. Only times are committed, never audio.

Tempo and beats, from the attacks of the whole mix and of its highs, timed to a millisecond or two:
1. Tempo: the beat whose own lag and four-beat lag the low band's onsets repeat at best, as a first guess.
2. Grid: the sixteenths the attacks fall on, followed from the clearest stretch outwards in overlapping
   windows and then smoothed. These tracks' tempo creeps (boss.wav from 137 to 140 BPM), and a beat which is
   only half a sixteenth out is already heard. Nothing is timed by the onsets of steps 1, 4 and 6: those
   are seen through long windows, some tens of milliseconds late.
3. Beats: the one of the four sixteenths which the low band's onsets (kick and bass) fall on the most.
4. Downbeat: the beat of four which carries the strongest low hits (Davies and Plumbley, EUSIPCO 2006,
   likewise let each of the four positions collect evidence over the whole track). Low: kick and bass.

The hits to play on are the clear drum hits alone, kick and snare, on those beats:
5. Spectrum: 46 ms windows, 10 ms apart. What holds its pitch is taken out, as the median of each bin over a
   third of a second (after Fitzgerald's harmonic/percussive separation, DAFx 2010): bass lines, guitars and
   pads go, strikes stay.
6. Kick: rises of what is left from 30 to 130 Hz. Snare: rises in its body (180 to 400 Hz) and in its crack
   (2 to 6 kHz) together, so that neither a tom nor a cymbal passes for it. Hats (over 7 kHz) are only
   measured, to say how much of the track they are: no note is put on them.
7. A beat has a hit if a kick or a snare on it is clear (CLEAR of the track's strong ones). The snare wins,
   as a kick often sounds with it. Beats without one are the space between the phrases.
"""
import array
import bisect
import cmath
import math
import os
import random
import re
import struct
import subprocess
import sys
import wave
import zlib
from concurrent.futures import ProcessPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
OUT = os.path.join(ROOT, "game/stealth/battle/beatmaps.lua")
TRACKS = (
    "game/assets/music/battle.wav",
    "game/assets/music/boss.wav",
    "game/assets/music/boss_final.wav",
)
# For a track whose downbeat is heard elsewhere than found: path -> beats to move it later by (0 to 3)
DOWNBEAT_SHIFT = {}
CUTOFFS = (100, 150, 250)  # Hz; the one whose onsets repeat best is used
HOP = 0.01  # seconds between points of the envelope
CLEAR = 0.4  # of a band's strong rises: what counts as a hit
LATE = 0.035  # seconds the low band's onsets are seen after the attack
WINDOW = 16.0  # seconds: of attacks, from which the grid is fitted at a place
SIZE = 1024  # samples of a window, at 22050 Hz
SPAN = 17  # windows each side over which a held pitch is a median
RANGES = {"kick": (30, 130), "body": (180, 400), "crack": (2000, 6000), "hats": (7000, 11000)}  # Hz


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
    return normalise(rise)


def normalise(rise):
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


def spectrogram(path):
    """Magnitudes every HOP of the bins of RANGES: {range: [[bin's value in each window]]}."""
    with wave.open(path, "rb") as f:
        rate, channels = f.getframerate(), f.getnchannels()
        data = array.array("h", f.readframes(f.getnframes()))
    step = max(1, round(rate / 22050))
    width = step * channels
    samples = [sum(v) / (32768.0 * width) for v in zip(*[data[i::width] for i in range(width)])]
    rate /= step
    order = [int(format(i, "010b")[::-1], 2) for i in range(SIZE)]
    stages = [(n, [cmath.exp(-2j * math.pi * k / n) for k in range(n // 2)]) for n in (2 ** b for b in range(1, 11))]
    window = [0.5 - 0.5 * math.cos(2 * math.pi * i / SIZE) for i in range(SIZE)]
    x = [0.0] * (SIZE // 2) + samples + [0.0] * (SIZE * 2)
    frames = int(len(samples) / rate / HOP)

    def fft(values):
        a = [values[i] for i in order]
        for n, twiddles in stages:
            half = n // 2
            for start in range(0, SIZE, n):
                mid = start + half
                top = a[start:mid]
                bottom = [p * q for p, q in zip(a[mid:start + n], twiddles)]
                a[start:mid] = [p + q for p, q in zip(top, bottom)]
                a[mid:start + n] = [p - q for p, q in zip(top, bottom)]
        return a

    hz = rate / SIZE
    bins = {name: range(max(1, round(lo / hz)), min(SIZE // 2, round(hi / hz) + 1)) for name, (lo, hi) in RANGES.items()}
    out = {name: [[0.0] * frames for _ in wanted] for name, wanted in bins.items()}
    for f in range(0, frames, 2):
        first, second = int(f * HOP * rate), int((f + 1) * HOP * rate)
        # two real windows through one FFT
        z = fft([complex(p * w, q * w) for p, q, w in zip(x[first:first + SIZE], x[second:second + SIZE], window)])
        for k, sign in enumerate((1, -1)):
            if f + k < frames:
                for name, wanted in bins.items():
                    for row, b in zip(out[name], wanted):
                        row[f + k] = abs(z[b] + sign * z[-b % SIZE].conjugate()) / 2
    return out


def rises(rows, held_out):
    """Per window, how much the energy of the bins rose over three windows before; held_out: without what holds."""
    total = [0.0] * len(rows[0])
    for row in rows:
        if held_out:
            row = [max(0.0, v - sorted(row[max(0, i - SPAN):i + SPAN + 1])[len(row[max(0, i - SPAN):i + SPAN + 1]) // 2])
                   for i, v in enumerate(row)]
        energy = [v * v for v in row]
        for i in range(3, len(energy)):
            if energy[i] > energy[i - 3]:
                total[i] += energy[i] - energy[i - 3]
    return total


def against_strong(rise):
    """Each value against the strong rises of the track (the 90th percentile of the peaks)."""
    peaks = sorted(v for i, v in enumerate(rise[1:-1], 1) if rise[i - 1] < v >= rise[i + 1])
    top = peaks[int(len(peaks) * 0.9)] or 1.0
    return [v / top for v in rise]


def drums(path):
    """Per window: how clear a kick, a snare and a hat are, and "low": any rise down there, held pitches too."""
    found = spectrogram(path)
    part = {name: against_strong(rises(rows, True)) for name, rows in found.items()}
    return {"kick": part["kick"], "snare": [min(b, c) for b, c in zip(part["body"], part["crack"])],
            "hats": part["hats"], "low": against_strong(rises(found["kick"], False))}


def on(function, t, reach=0.04):
    """The clearest within reach of time t."""
    return max(function[max(0, int((t - reach) / HOP)):int((t + reach) / HOP) + 2], default=0.0)


def heard(found, t):
    """What is at time t: "snare", "kick", "hats" (no drum to play on), "held" (a bass note without a strike)
    or "nothing"."""
    for name in ("snare", "kick", "hats"):
        if on(found[name], t) >= CLEAR:
            return name
    return "held" if on(found["low"], t) >= CLEAR else "nothing"


KINDS = ("kick", "snare", "hats", "held", "nothing")


def count(found, times):
    kinds = [heard(found, t) for t in times]
    return "%4d: " % len(times) + "  ".join("%s %d%%" % (k, 100 * kinds.count(k) / max(1, len(times))) for k in KINDS)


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


def attacks(samples, rate):
    """(seconds, strength) of every sharp rise of the level, to a millisecond or two: 6 ms windows, 1 ms apart."""
    total = [0.0]
    for v in samples:
        total.append(total[-1] + v * v)
    half, n = int(rate * 0.003), int(len(samples) * 1000 / rate)
    envelope = []
    for i in range(n):
        centre = int(i * rate / 1000)
        a, b = max(0, centre - half), min(len(samples), centre + half)
        envelope.append(math.log1p(math.sqrt(max(0.0, total[b] - total[a]) / max(1, b - a)) * 32768 / 300))
    rise = [0.0] * n
    for i in range(10, n - 10):
        rise[i] = max(0.0, sum(envelope[i:i + 8]) - sum(envelope[i - 8:i])) / 8
    top = sorted(rise)[int(n * 0.995)] or 1.0
    return [(i / 1000, rise[i] / top) for i in range(30, n - 30)
            if rise[i] > 0.25 * top and rise[i - 1] < rise[i] == max(rise[i - 30:i + 31])]


def sixteenths(found, bpm, duration):
    """The times of the track's sixteenths, from its attacks (in order), for a tempo near bpm which may creep."""
    times = [t for t, _ in found]

    def fit(centre, periods, expected=None):
        """(how much the attacks agree, period, a time on the grid) for the best period around centre."""
        window = found[bisect.bisect_left(times, centre - WINDOW / 2):bisect.bisect_left(times, centre + WINDOW / 2)]
        if len(window) < 10:
            return None
        total = sum(v for _, v in window)
        best = None
        for period in periods:
            z = sum(v * cmath.exp(2j * math.pi * (t - centre) / period) for t, v in window) / total
            anchor = centre + cmath.phase(z) / (2 * math.pi) * period
            score = abs(z)
            if expected is not None:
                off = (anchor - expected + period / 2) % period - period / 2
                score -= (off / 0.03) ** 2 * 0.1
                anchor = expected + off
            if best is None or score > best[0]:
                best = (score, period, anchor)
        return best

    first = 60 / bpm / 4
    centres = [WINDOW / 2 + k * WINDOW / 4 for k in range(int((duration - WINDOW) / (WINDOW / 4)) + 1)]
    free = [fit(c, [first * (1 + k * 0.0002) for k in range(-100, 101)]) for c in centres]
    seed = max((i for i in range(len(centres)) if free[i]), key=lambda i: free[i][0])
    # (index of a sixteenth, its time, weight), the seed's anchor being number 0
    anchors = [(0, free[seed][2], free[seed][0] ** 2)]
    for step in (1, -1):
        number, anchor, period = 0, free[seed][2], free[seed][1]
        i = seed + step
        while 0 <= i < len(centres):
            ahead = round((centres[i] - anchor) / period)
            found_here = fit(centres[i], [period * (1 + k * 0.0002) for k in range(-20, 21)],
                             anchor + ahead * period)
            # a stretch with little to hear is carried on at the tempo before it
            if found_here and found_here[0] > 0.12:
                score, period, anchor = found_here
                number += ahead
                anchors.append((number, anchor, score ** 2))
            i += step
    anchors.sort()

    def time_of(number):
        """A straight line through the anchors near this sixteenth, the nearer the heavier."""
        spread = WINDOW / first
        near = [(n, t, w * math.exp(-0.5 * ((n - number) / spread) ** 2)) for n, t, w in anchors]
        if sum(w for _, _, w in near) < 1e-6:
            near = [(n, t, 1.0) for n, t, _ in (anchors[:6] if number < anchors[0][0] else anchors[-6:])]
        total = sum(w for _, _, w in near)
        x, y = sum(w * n for n, _, w in near) / total, sum(w * t for _, t, w in near) / total
        slope = sum(w * (n - x) * (t - y) for n, t, w in near) / sum(w * (n - x) ** 2 for n, _, w in near)
        return y + slope * (number - x)

    number = anchors[0][0] - int(anchors[0][1] / first) - 8
    out = []
    while True:
        t = time_of(number)
        if t >= duration - 0.001:
            return out
        if t >= 0:
            out.append(t)
        number += 1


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


def local_tempo(beats):
    """Slowest and fastest tempo over any 16 beats."""
    found = [960.0 / (b - a) for a, b in zip(beats, beats[16:])]
    return min(found), max(found)


def click_sounds(rate):
    """Low: a knock; mid: a burst of noise, like a clap; high: a short bright tick."""
    noise = random.Random(1)

    def tone(pitch, seconds, size):
        n = int(seconds * rate)
        return [int(size * math.sin(2 * math.pi * pitch * k / rate) * (1 - k / n)) for k in range(n)]

    n = int(0.05 * rate)
    clap = [int(13000 * noise.uniform(-1, 1) * (1 - k / n) ** 2) for k in range(n)]
    return tone(420, 0.07, 19000), clap, tone(3800, 0.018, 12000)


def click_track(path, hits, bands, target):
    with wave.open(path, "rb") as f:
        params, rate, channels = f.getparams(), f.getframerate(), f.getnchannels()
        data = array.array("h", f.readframes(f.getnframes()))
    for i in range(len(data)):
        data[i] = data[i] >> 1
    sounds = click_sounds(rate)
    for t, band in zip(hits, bands):
        start = int(t * rate)
        for k, value in enumerate(sounds[band]):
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


def plot(path, beats, downbeat, found, hits, bands, title, target):
    """20 s from half a minute in: the kick, snare and hat rises, the clear line, the beats (red: a bar's first)
    and the hits chosen. Beside it, as <target>_spectrum.png, ffmpeg's spectrogram of the same 20 s."""
    width, height, start = 2000, 640, 30
    image = bytearray(b"\xff" * width * height * 3)

    def box(x0, y0, x1, y1, colour):
        x0, x1 = max(0, int(x0)), min(width, int(x1))
        for y in range(max(0, int(y0)), min(height, int(y1))):
            image[(y * width + x0) * 3:(y * width + x1) * 3] = bytes(colour) * max(0, x1 - x0)

    def x_of(t):
        return (t - start) / 20 * width

    for i, t in enumerate(beats):
        if start <= t < start + 20:
            first = (i - downbeat) % 4 == 0
            box(x_of(t), 40, x_of(t) + (3 if first else 1), 600, (220, 30, 30) if first else (185, 185, 185))
    labels = [(8, 8, title)]
    for k, (name, colour) in enumerate((("kick", (235, 140, 0)), ("snare", (60, 160, 60)), ("hats", (20, 150, 200)))):
        base = 200 + k * 160
        box(0, base, width, base + 1, (120, 120, 120))
        box(0, base - CLEAR * 80, width, base - CLEAR * 80 + 1, (130, 40, 170))
        for i in range(int(start / HOP), min(len(found[name]), int((start + 20) / HOP))):
            x = x_of(i * HOP)
            box(x, base - min(1.6, found[name][i]) * 80, x + 2, base, colour)
        labels.append((8, base - 130, name + (" (not played)" if name == "hats" else "")))
    for t, band in zip(hits, bands):
        if start <= t < start + 20:
            box(x_of(t) - 6, 604, x_of(t) + 6, 624, (235, 140, 0) if band == 1 else (60, 160, 60))
    labels.append((8, 604, "played"))

    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

    rows = b"".join(b"\0" + bytes(image[y * width * 3:(y + 1) * width * 3]) for y in range(height))
    with open(target, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
    draw = ",".join("drawtext=fontfile='C\\:/Windows/Fonts/arial.ttf':text='%s':x=%d:y=%d:fontsize=20:"
                    "box=1:boxcolor=white@0.8" % (text.replace(",", "\\,"), x, y) for x, y, text in labels)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", target, "-vf", draw, "-frames:v", "1",
                    "-update", "1", target + ".png"], check=True)
    os.replace(target + ".png", target)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", str(start), "-t", "20", "-i", path, "-lavfi",
                    "showspectrumpic=s=2000x640:fscale=log:legend=1", target[:-4] + "_spectrum.png"], check=True)


def analyse(job):
    path, clicks, plots, audit = job
    full = os.path.join(ROOT, path)
    samples, rate, duration = load(full)
    tried = []
    for cutoff in CUTOFFS:
        envelope = level(lowpass(samples, rate, cutoff), rate)
        onset = novelty(envelope)
        bpm, repeats = tempo(onset)
        tried.append((repeats, cutoff, bpm, envelope, onset))
    repeats, cutoff, bpm, envelope, onset = max(tried, key=lambda t: t[0])
    highs = [v - w for v, w in zip(samples, lowpass(samples, rate, 1500))]
    sharp = sorted(attacks(samples, rate) + attacks(highs, rate))
    grid = sixteenths(sharp, bpm, duration)
    # the beats are the sixteenths, every fourth, under the low band's onsets, which are seen LATE
    low = peaks_of(onset)
    times = [t for t, _ in low]
    carried = [sum(strength_at(low, times, t + LATE, LATE)[1] for t in grid[k::4]) for k in range(4)]
    first = carried.index(max(carried))
    beats = grid[first::4]
    gaps = sorted(b - a for a, b in zip(beats, beats[1:]))
    beat = gaps[len(gaps) // 2]
    # The loop: the gap from the last beat round to the first should be about a beat
    while len(beats) > 2 and duration - beats[-1] + beats[0] < 0.6 * beat:
        beats.pop()
    # the low onsets are seen late here too
    profile, agree = accents([t + LATE for t in beats], low)
    order = sorted(range(4), key=lambda k: -profile[k])
    downbeat = (order[0] + DOWNBEAT_SHIFT.get(path, 0)) % 4
    found = drums(full)
    hits, bands = [], []
    for t in beats:
        kind = heard(found, t)
        if kind in ("kick", "snare"):
            hits.append(t)
            bands.append(1 if kind == "kick" else 2)
    eighths = [a + (b - a) * k / 2 for a, b in zip(beats, beats[1:]) for k in range(2)]
    times = [t for t, _ in sharp]
    off = []
    for t in hits:
        near = sharp[bisect.bisect_left(times, t - 0.07):bisect.bisect_right(times, t + 0.07)]
        if near:
            off.append(max(near, key=lambda p: p[1])[0] - t)
    stats = {
        "cutoff": cutoff, "repeats": repeats, "carried": [round(c / max(carried), 2) for c in carried],
        "off": (sorted(map(abs, off))[len(off) // 2], sum(abs(v) <= 0.03 for v in off) / len(hits)),
        "profile": profile, "agree": agree,
        "confidence": 1 - profile[order[1]] / profile[order[0]], "bpm": 60.0 / beat,
        "tried": [(t[1], t[2], round(t[0], 2)) for t in tried], "range": local_tempo(beats),
        "loop_gap": (duration - beats[-1] + beats[0]) / beat,
        "audit": ["beats   " + count(found, beats), "eighths " + count(found, eighths)],
    }
    if audit:
        for name, values in audit.items():
            stats["audit"].append("%-7s " % name + count(found, values))
    name = os.path.splitext(os.path.basename(path))[0]
    if clicks:
        click_track(full, hits, bands, os.path.join(clicks, name + "_bands.m4a"))
    if plots:
        plot(full, beats, downbeat, found, hits, bands, "%s  %.2f BPM, 30 to 50 s" % (name, 60 / beat),
             os.path.join(plots, name + "_drums.png"))
    return path, {"duration": duration, "bpm": 60.0 / beat, "downbeat": downbeat + 1, "beats": beats,
                  "hits": hits, "bands": bands}, stats


def numbers(values):
    text = ["%.3f" % v for v in values]
    return ["\t\t\t" + ", ".join(text[i:i + 14]) + "," for i in range(0, len(text), 14)]


def entry(path, track):
    return "\n".join(['\t["%s"] = {' % path,
                      "\t\tbpm = %.3f, duration = %.4f, downbeat = %d," % (
                          track["bpm"], track["duration"], track["downbeat"]),
                      "\t\tbeats = {"] + numbers(track["beats"]) + ["\t\t},", "\t\thits = {"]
                     + numbers(track["hits"]) + ["\t\t},", "\t\tbands = {"]
                     + ["\t\t\t" + ", ".join("%d" % b for b in track["bands"][i:i + 32]) + ","
                        for i in range(0, len(track["bands"]), 32)] + ["\t\t},", "\t},"])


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
    old = {path: text for path, text in old.items() if path in TRACKS}
    before = {}
    if "--audit" in sys.argv:
        # another map's hits and onsets, to be counted by what is heard there
        text = open(sys.argv[sys.argv.index("--audit") + 1], encoding="utf-8").read()
        for m in re.finditer(r'\["([^"]+)"\] = \{(.*?)\n\t\},', text, re.S):
            for key in ("hits", "onsets"):
                part = re.search(r"\b%s = \{(.*?)\}" % key, m.group(2), re.S)
                if part:
                    before.setdefault(m.group(1), {})[key] = [float(v) for v in part.group(1).split(",") if v.strip()]
    jobs = [(path, clicks, plots, before.get(path)) for path in TRACKS if os.path.exists(os.path.join(ROOT, path))]
    with ProcessPoolExecutor() as pool:
        for path, track, s in pool.map(analyse, jobs):
            old[path] = entry(path, track)
            print("%s: low-pass %d Hz (tried (cutoff, BPM, repeat score) %s)" % (path, s["cutoff"], s["tried"]))
            print("    %.2f BPM, %d beats, %.1f to %.1f over 16 beats, loop gap %.2f beats" % (
                s["bpm"], len(track["beats"]), s["range"][0], s["range"][1], s["loop_gap"]))
            print("    low band on each sixteenth of a beat %s" % s["carried"])
            print("    accent of beats 0..3: %s; downbeat = beat %d, %d%% clear of the next, agreed by %d%% of"
                  " 8 bar stretches" % (" ".join("%.2f" % v for v in s["profile"]), track["downbeat"] - 1,
                                        s["confidence"] * 100, s["agree"] * 100))
            print("    what is heard at:")
            for line in s["audit"]:
                print("        " + line)
            print("    %d drum hits on %d beats (%d kick, %d snare; %.2f a second); attack from a hit: half within"
                  " %.0f ms, %d%% within 30 ms" % (len(track["hits"]), len(track["beats"]), track["bands"].count(1),
                                                   track["bands"].count(2), len(track["hits"]) / track["duration"],
                                                   s["off"][0] * 1000, s["off"][1] * 100))
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("-- Beat times (seconds) of the combat tracks, the beats with a clear drum hit and each hit's drum (1 kick,\n"
                "-- 2 snare), by path.\n"
                "-- Written by tools/gen_beatmaps.py.\n"
                "return {\n" + "\n".join(old[k] for k in sorted(old)) + "\n}\n")
    print("wrote " + OUT)


if __name__ == "__main__":
    main()
