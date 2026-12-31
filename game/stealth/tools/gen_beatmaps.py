"""Finds the beat of every combat music track from its low end (kick and bass) and writes
game/stealth/battle/beatmaps.lua, which the rhythm combat (battle/beatclock.lua) reads. Standard library
only; the click tracks need ffmpeg.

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

The hits to play on, from three bands (low: kick and bass, mid: the crack of snare and clap, high: cymbals and hats),
all placed on the grid:
5. Sections: where the sound's shape over 4 bars differs most from the 4 before, the instruments changed
   (Foote's novelty, 2000).
6. In each section a band counts as much as it is heard there and as regularly as it hits the same
   eighths of the bar. Mid and high onsets are rises of the spectrum, each bin against its neighbours of
   just before, so a sliding or wavering note is not an onset (as in Boeck and Widmer's SuperFlux).
7. Pattern: per bar, the eighths with a hit, strongest first, thinned to a playable density, each given
   to the band which carries it. Enemy blows are placed on these.
8. Onsets: every beat with a clear hit, and every eighth between beats with a strong one. The notes of a
   move are placed on these.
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
CLOSEST = 0.36  # seconds: hits of the pattern are no closer than this
BANDS = ("low", "mid", "high")
LATE = 0.035  # seconds the low band's onsets are seen after the attack
WINDOW = 16.0  # seconds: of attacks, from which the grid is fitted at a place
METRE = (2.0, 1.0, 1.3, 1.0, 1.5, 1.0, 1.3, 1.0)  # the eighths of a bar, by how much they matter
MID, HIGH = (1500, 5000), (6000, 11000)  # Hz: the snare's crack; cymbals and hats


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


def spectra(path):
    """Per HOP: the onset rise of the mid and high band, their energy, and the energy of 12 bands."""
    with wave.open(path, "rb") as f:
        rate, channels = f.getframerate(), f.getnchannels()
        data = array.array("h", f.readframes(f.getnframes()))
    step = max(1, round(rate / 22050))
    width = step * channels
    parts = [data[i::width] for i in range(width)]
    samples = [sum(v) / (32768.0 * width) for v in zip(*parts)]
    rate /= step
    size = 512
    order = [int(format(i, "09b")[::-1], 2) for i in range(size)]
    stages = [(n, [cmath.exp(-2j * math.pi * k / n) for k in range(n // 2)]) for n in (2 ** b for b in range(1, 10))]
    window = [0.5 - 0.5 * math.cos(2 * math.pi * i / size) for i in range(size)]
    pad = [0.0] * (size // 2)
    x = pad + samples + pad + [0.0] * size
    frames = int(len(samples) / rate / HOP)

    def fft(values):
        a = [values[i] for i in order]
        for n, twiddles in stages:
            half = n // 2
            for start in range(0, size, n):
                mid = start + half
                top = a[start:mid]
                bottom = [p * q for p, q in zip(a[mid:start + n], twiddles)]
                a[start:mid] = [p + q for p, q in zip(top, bottom)]
                a[mid:start + n] = [p - q for p, q in zip(top, bottom)]
        return a

    hz = rate / size
    bands = [range(int(lo / hz), min(size // 2, int(hi / hz))) for lo, hi in (MID, HIGH)]
    edges = [int(40 * (rate / 2 / 40) ** (i / 12) / hz) for i in range(13)]
    rises, energies, shape = ([], []), ([], []), []
    history = []
    for f in range(0, frames, 2):
        first, second = int(f * HOP * rate), int((f + 1) * HOP * rate)
        # two real windows through one FFT
        out = fft([complex(p * w, q * w) for p, q, w in
                   zip(x[first:first + size], x[second:second + size], window)])
        pair = []
        for sign in (1, -1):
            pair.append([abs(out[k] + sign * out[-k % size].conjugate()) / 2 for k in range(size // 2)])
        for mags in pair[:frames - f]:
            log = [math.log1p(10 * m) for m in mags]
            history.append(log)
            before = history.pop(0) if len(history) > 2 else log
            for b, bins in enumerate(bands):
                rises[b].append(sum(max(0.0, log[k] - max(before[k - 1:k + 2])) for k in bins))
                energies[b].append(math.sqrt(sum(mags[k] ** 2 for k in bins)))
            shape.append([sum(m * m for m in mags[edges[i]:max(edges[i] + 1, edges[i + 1])]) for i in range(12)])
    return rises, energies, shape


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


def on_grid(peaks, grid):
    """The onsets moved by the median of how far the clear ones are from the grid: they are seen late."""
    off = []
    for t, v in peaks:
        i = bisect.bisect(grid, t)
        d = min((t - grid[j] for j in (i - 1, i) if 0 <= j < len(grid)), key=abs)
        if v > 0.5:
            off.append(d)
    shift = sorted(off)[len(off) // 2] if off else 0.0
    return [(t - shift, v) for t, v in peaks]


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


def bar_slots(beats, downbeat, duration):
    """Per bar, the times of its eight eighths (None outside the track)."""
    ends = beats + [duration + beats[0]]
    bars = []
    for first in range(downbeat - 4 if downbeat else 0, len(beats), 4):
        slots = []
        for s in range(8):
            i = first + s // 2
            slots.append(ends[i] + (ends[i + 1] - ends[i]) * 0.5 * (s % 2) if 0 <= i < len(beats) else None)
        bars.append(slots)
    return bars


def sections(bars, shape):
    """Indices of the bars which start a section."""
    spectra = []
    for bar in bars:
        known = [t for t in bar if t is not None]
        part = shape[int(known[0] / HOP):int(known[-1] / HOP) + 1] or [shape[-1]]
        spectra.append([10 * math.log10(sum(column) / len(part) + 1e-6) for column in zip(*part)])
    n = len(spectra)

    def change(i):
        before = [sum(c) / len(c) for c in zip(*spectra[max(0, i - 4):i])]
        after = [sum(c) / len(c) for c in zip(*spectra[i:i + 4])]
        return math.sqrt(sum((a - b) ** 2 for a, b in zip(before, after)) / len(before))

    novel = [change(i) if 4 <= i <= n - 4 else 0.0 for i in range(n)]
    # at least 2 dB in the root mean square of the bands, and well above the usual
    typical = sorted(novel)[n // 2]
    threshold = max(2.0, typical * 1.6)
    starts = [0]
    for i in sorted(range(n), key=lambda i: -novel[i]):
        if novel[i] >= threshold and all(abs(i - j) >= 8 for j in starts + [n]):
            starts.append(i)
    return sorted(starts)


def band_weights(bars, starts, peaks, energies):
    """Per section, how much each band carries it: 0 to 1."""
    loud = [sorted(e)[int(len(e) * 0.8)] or 1.0 for e in energies]
    weights = []
    for a, b in zip(starts, starts[1:] + [len(bars)]):
        found = []
        for band in range(3):
            times = [t for t, _ in peaks[band]]
            means = [0.0] * 8
            for s in range(8):
                values = [strength_at(peaks[band], times, bar[s])[1] for bar in bars[a:b] if bar[s] is not None]
                means[s] = sum(values) / max(1, len(values))
            ordered = sorted(means)
            contrast = sum(ordered[-3:]) / 3 - 0.5 * ordered[2]
            known = [t for bar in bars[a:b] for t in bar if t is not None]
            part = energies[band][int(known[0] / HOP):int(known[-1] / HOP) + 1] or [0.0]
            heard = min(1.0, sum(part) / len(part) / (0.6 * loud[band]))
            found.append(max(0.0, contrast) * heard ** 2)
        top = max(found) or 1.0
        weights.append([v / top for v in found])
    return weights


def pattern(bars, starts, weights, peaks, duration):
    """The hits to play on: per bar, the eighths which have a hit in it and its neighbours of the same
    section, strongest first, no two closer than CLOSEST, each with the band (0 low, 1 mid, 2 high)
    which carries it. Returns (hits, bands, share of them on an onset heard there)."""
    times = [[t for t, _ in band] for band in peaks]
    heard = [[[strength_at(peaks[b], times[b], t) if t is not None else (None, 0.0) for t in bar]
              for bar in bars] for b in range(3)]
    hits, chosen_bands = [], []
    real = 0
    for i, bar in enumerate(bars):
        section = bisect.bisect(starts, i) - 1
        first, last = starts[section], (starts + [len(bars)])[section + 1]
        score, raw = [], []
        for s in range(8):
            values = []
            for b in range(3):
                near = [heard[b][k][s][1] for k in range(max(first, i - 2), min(last, i + 3))]
                values.append(0.5 * (sum(near) / len(near) + heard[b][i][s][1]))
            # a band which is hardly there in this section has no say
            raw.append([v if w >= 0.2 else 0.0 for v, w in zip(values, weights[section])])
            score.append([v * w for v, w in zip(values, weights[section])])
        chosen = []
        # the next bar's downbeat, if something is heard there, is not crowded out from before it
        after = bars[i + 1][0] if i + 1 < len(bars) else None
        if after is None or not any(heard[b][i + 1][0][1] for b in range(3)):
            after = math.inf
        # thinning keeps the downbeat before other beats, and beats before the eighths between
        for s in sorted(range(8), key=lambda s: -max(score[s]) * METRE[s]):
            if max(score[s]) < 0.15 or bar[s] is None:
                continue
            # A snare cracks above where a kick reaches, so where the middle beats the low end it is one.
            # Hats ring along with everything: high only where neither comes near it
            low, mid, high = raw[s]
            top = max(low, mid, high)
            band = 1 if mid > low and mid >= 0.75 * top else 0 if low >= 0.75 * top else 1 if mid >= 0.75 * top else 2
            on = heard[band][i][s][1] > 0
            t = bar[s]
            if after - t >= CLOSEST and all(abs(t - u) >= CLOSEST for u, _, _ in chosen) and (not hits or t - hits[-1] >= CLOSEST):
                chosen.append((t, band, on))
        # a stretch without hits still has to be playable: the first and third beat
        if not chosen:
            chosen = [(bar[s], 0, False) for s in (0, 4)
                      if bar[s] is not None and (not hits or bar[s] - hits[-1] >= CLOSEST)]
        for t, band, on in sorted(chosen):
            if 0 <= t < duration - 0.001:
                hits.append(t)
                chosen_bands.append(band)
                real += on
    return hits, chosen_bands, real / max(1, len(hits))


def clear_onsets(beats, weights, starts, bars, peaks):
    """The hits a move's notes are put on: (seconds, band) of every beat with a clear hit and every eighth
    between beats with a strong one. Of the bands which have one there, the one carrying the section wins."""
    eighths = []
    for a, b in zip(beats, beats[1:]):
        eighths += [(a, True), ((a + b) / 2, False)]
    times = [[t for t, _ in band] for band in peaks]
    begins = [next(t for t in bars[i] if t is not None) for i in starts]
    out = []
    for slot, beat in eighths:
        section = max(0, bisect.bisect(begins, slot + 0.01) - 1)
        best = None
        for band in range(3):
            v = strength_at(peaks[band], times[band], slot, 0.04)[1]
            score = v * max(0.25, weights[section][band])
            # cymbals ring through everything: only a clear tick counts
            needed = (0.4 if beat else 0.55) + (0.15 if band == 2 else 0.0)
            if v >= needed and (best is None or score > best[0]):
                best = (score, band)
        if best:
            out.append((slot, best[1]))
    return out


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


def plot(path, duration, beats, downbeat, peaks, energies, hits, bands, starts, bars, weights, title, target):
    """Top: the whole track, each band's level and the sections (purple) with the bands' weights. Below:
    20 s across a change of section, with each band's onsets and the hits chosen (coloured by band)."""
    colours = ((235, 140, 0), (60, 160, 60), (20, 150, 200))
    width, height = 2000, 900
    image = bytearray(b"\xff" * width * height * 3)

    def box(x0, y0, x1, y1, colour):
        x0, x1 = max(0, int(x0)), min(width, int(x1))
        for y in range(max(0, int(y0)), min(height, int(y1))):
            image[(y * width + x0) * 3:(y * width + x1) * 3] = bytes(colour) * max(0, x1 - x0)

    begins = [next(t for t in bars[i] if t is not None) for i in starts]
    for b in range(3):
        energy = energies[b]
        top = sorted(energy)[int(len(energy) * 0.98)] or 1
        base = 120 + b * 80
        for x in range(width):
            a, z = int(x / width * len(energy)), int((x + 1) / width * len(energy))
            part = energy[a:max(a + 1, z)]
            box(x, base - min(1.0, sum(part) / len(part) / top) * 70, x + 1, base, colours[b])
    labels = [(8, 8, title)]
    for i, t in enumerate(begins):
        x = t / duration * width
        box(x - 1, 40, x + 2, 290, (130, 40, 170))
        labels.append((int(x) + 5, 290, "%d s" % t))
        labels.append((int(x) + 5, 312, " ".join("%s%d" % (n[0].upper(), w * 9) for n, w in zip(BANDS, weights[i]))))
    # the excerpt: around the first change of section after half a minute
    change = next((t for t in begins[1:] if 30 < t < duration - 12), min(40, max(0, duration - 20)))
    start = max(0, int(change) - 8)

    def x_of(t):
        return (t - start) / 20 * width

    for i, t in enumerate(beats):
        if start <= t < start + 20:
            bar = (i - downbeat) % 4 == 0
            box(x_of(t) - (1 if bar else 0), 350, x_of(t) + (2 if bar else 1), 860,
                (220, 30, 30) if bar else (190, 190, 190))
    for t in begins:
        if start <= t < start + 20:
            box(x_of(t) - 4, 350, x_of(t) + 3, 860, (130, 40, 170))
    for b in range(3):
        base = 490 + b * 120
        box(0, base, width, base + 1, (120, 120, 120))
        for t, v in peaks[b]:
            if start <= t < start + 20:
                box(x_of(t) - 3, base - v / 1.2 * 100, x_of(t) + 3, base, colours[b])
        labels.append((8, base - 110, "%s onsets" % BANDS[b]))
    for t, b in zip(hits, bands):
        if start <= t < start + 20:
            box(x_of(t) - 7, 760 + b * 30, x_of(t) + 7, 786 + b * 30, colours[b])
    labels.append((8, 866, "%d to %d s. Hits played\\: low (orange), mid (green), high (blue) rows; red = downbeat,"
                   " grey = beat, purple = new section" % (start, start + 20)))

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


def analyse(job):
    path, clicks, plots = job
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
    rises, energies, shape = spectra(full)
    by_band = [on_grid(found, grid) for found in [peaks_of(onset)] + [peaks_of(normalise(r)) for r in rises]]
    # the beats are the sixteenths, every fourth, under the low band's onsets, which are seen LATE
    low = peaks_of(onset)
    heard = [t for t, _ in low]
    carried = [sum(strength_at(low, heard, t + LATE, LATE)[1] for t in grid[k::4]) for k in range(4)]
    first = carried.index(max(carried))
    beats = grid[first::4]
    peaks = by_band[0]
    gaps = sorted(b - a for a, b in zip(beats, beats[1:]))
    beat = gaps[len(gaps) // 2]
    # The loop: the gap from the last beat round to the first should be about a beat
    while len(beats) > 2 and duration - beats[-1] + beats[0] < 0.6 * beat:
        beats.pop()
    profile, agree = accents(beats, peaks)
    order = sorted(range(4), key=lambda k: -profile[k])
    found = order[0]
    downbeat = (found + DOWNBEAT_SHIFT.get(path, 0)) % 4
    # the low band's level comes from the filtered signal, as above
    energies = [envelope, energies[0], energies[1]]
    bars = bar_slots(beats, downbeat, duration)
    starts = sections(bars, shape)
    weights = band_weights(bars, starts, by_band, energies)
    hits, bands, real = pattern(bars, starts, weights, by_band, duration)
    onsets = [(t, b) for t, b in clear_onsets(beats, weights, starts, bars, by_band) if 0 <= t < duration - 0.001]
    section_times = [next(t for t in bars[i] if t is not None) for i in starts]
    times = [t for t, _ in sharp]
    off = []
    for t in (a + (b - a) * k / 2 for a, b in zip(beats, beats[1:]) for k in range(2)):
        near = sharp[bisect.bisect_left(times, t - 0.05):bisect.bisect_right(times, t + 0.05)]
        if near:
            off.append(max(near, key=lambda p: p[1])[0] - t)
    off.sort()
    stats = {
        "cutoff": cutoff, "repeats": repeats, "carried": [round(c / max(carried), 2) for c in carried],
        "off": (off[len(off) // 2], sorted(map(abs, off))[len(off) // 2]), "profile": profile, "agree": agree,
        "confidence": 1 - profile[order[1]] / profile[order[0]], "bpm": 60.0 / beat,
        "tried": [(t[1], t[2], round(t[0], 2)) for t in tried], "range": local_tempo(beats),
        "loop_gap": (duration - beats[-1] + beats[0]) / beat, "real": real,
    }
    stats["sections"] = [(round(t, 1), [round(w, 2) for w in weight]) for t, weight in zip(section_times, weights)]
    stats["keys"] = [bands.count(b) for b in range(3)]
    name = os.path.splitext(os.path.basename(path))[0]
    if clicks:
        click_track(full, hits, bands, os.path.join(clicks, name + "_bands.m4a"))
    if plots:
        plot(full, duration, beats, downbeat, by_band, energies, hits, bands, starts, bars, weights,
             "%s  %.2f BPM" % (name, 60 / beat), os.path.join(plots, name + "_bands.png"))
    return path, {"duration": duration, "bpm": 60.0 / beat, "downbeat": downbeat + 1, "beats": beats,
                  "hits": hits, "bands": [b + 1 for b in bands],
                  "onsets": [t for t, _ in onsets], "onsetBands": [b + 1 for _, b in onsets]}, stats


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
                        for i in range(0, len(track["bands"]), 32)] + ["\t\t},", "\t\tonsets = {"]
                     + numbers(track["onsets"]) + ["\t\t},", "\t\tonsetBands = {"]
                     + ["\t\t\t" + ", ".join("%d" % b for b in track["onsetBands"][i:i + 32]) + ","
                        for i in range(0, len(track["onsetBands"]), 32)] + ["\t\t},", "\t},"])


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
    jobs = [(path, clicks, plots) for path in TRACKS if os.path.exists(os.path.join(ROOT, path))]
    with ProcessPoolExecutor() as pool:
        for path, track, s in pool.map(analyse, jobs):
            old[path] = entry(path, track)
            print("%s: low-pass %d Hz (tried (cutoff, BPM, repeat score) %s)" % (path, s["cutoff"], s["tried"]))
            print("    %.2f BPM, %d beats, %.1f to %.1f over 16 beats, loop gap %.2f beats" % (
                s["bpm"], len(track["beats"]), s["range"][0], s["range"][1], s["loop_gap"]))
            print("    low band on each sixteenth of a beat %s; attack after an eighth: median %+.0f ms, "
                  "half within %.0f ms" % (s["carried"], s["off"][0] * 1000, s["off"][1] * 1000))
            print("    accent of beats 0..3: %s; downbeat = beat %d, %d%% clear of the next, agreed by %d%% of"
                  " 8 bar stretches" % (" ".join("%.2f" % v for v in s["profile"]), track["downbeat"] - 1,
                                        s["confidence"] * 100, s["agree"] * 100))
            print("    %d hits (%.2f a second), %d%% on an onset heard there" % (
                len(track["hits"]), len(track["hits"]) / track["duration"], s["real"] * 100))
            print("    %d onsets on eighths (%.2f a second)" % (
                len(track["onsets"]), len(track["onsets"]) / track["duration"]))
            print("    hits by band low/mid/high %s; sections (from, weights low mid high): %s" % (s["keys"], s["sections"]))
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("-- Beat times, hits (seconds) and the band of each hit (1 low, 2 mid, 3 high) of the combat tracks, by path.\n"
                "-- Written by tools/gen_beatmaps.py.\n"
                "return {\n" + "\n".join(old[k] for k in sorted(old)) + "\n}\n")
    print("wrote " + OUT)


if __name__ == "__main__":
    main()
