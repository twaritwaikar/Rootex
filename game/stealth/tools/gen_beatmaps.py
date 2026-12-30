"""Finds the beats of every combat music track and writes game/stealth/battle/beatmaps.lua, which the
rhythm combat (battle/beatclock.lua) reads. Standard library only.

    python game/stealth/tools/gen_beatmaps.py                  analyse, write, print how well it fits
    python game/stealth/tools/gen_beatmaps.py --clicks DIR     also a copy of each track with clicks on
                                                               the beats (high click: downbeat), to hear

The downloaded tracks in game/assets/music are not in git; a track which is missing keeps the entry it
already has in beatmaps.lua. Only beat times are committed, never audio.

Method: an onset envelope (spectral flux of a short FFT), the tempo of the constant grid which collects
the most of it, then a beat tracker which follows the music from there, as the tempo creeps. The loop
point is part of the grid: the beat after the last one is the first of the next round.
"""
import array
import cmath
import math
import os
import re
import sys
import wave
from concurrent.futures import ProcessPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
OUT = os.path.join(ROOT, "game/stealth/battle/beatmaps.lua")
# path -> (tempo if it is known, lowest and highest tempo to look for)
TRACKS = {
    # felt at 160: its 106.7 (every beat and a half) scores as high, and falls on half beats
    "game/assets/music/battle.wav": (None, 150, 170),
    "game/assets/music/boss.wav": (None, 80, 190),
    "game/assets/music/boss_final.wav": (None, 80, 190),
    "game/stealth/audio/music_battle.wav": (160, 80, 190),
    "game/stealth/audio/music_boss.wav": (140, 80, 190),
}
SIZE = 512  # FFT window at about 11 kHz
HOP = 64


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


def fft_plan(n):
    bits = n.bit_length() - 1
    order = [int(format(i, "0%db" % bits)[::-1], 2) for i in range(n)]
    stages = []
    size = 2
    while size <= n:
        stages.append((size, [cmath.exp(-2j * math.pi * k / size) for k in range(size // 2)]))
        size *= 2
    return order, stages


def fft(x, plan):
    order, stages = plan
    a = [x[i] for i in order]
    n = len(a)
    for size, twiddles in stages:
        half = size // 2
        for start in range(0, n, size):
            mid = start + half
            top = a[start:mid]
            bottom = [p * q for p, q in zip(a[mid:start + size], twiddles)]
            a[start:mid] = [p + q for p, q in zip(top, bottom)]
            a[mid:start + size] = [p - q for p, q in zip(top, bottom)]
    return a


def flux(samples):
    """Onset strength per hop: the whole spectrum, and only the low end (kick and bass)."""
    plan = fft_plan(SIZE)
    window = [0.5 - 0.5 * math.cos(2 * math.pi * i / SIZE) for i in range(SIZE)]
    bins = SIZE // 2
    low = 8  # up to about 170 Hz
    pad = [0.0] * (SIZE // 2)
    x = pad + samples + pad
    frames = (len(samples)) // HOP
    everything, bass = [0.0] * frames, [0.0] * frames
    # Two windows go through one FFT, as its real and imaginary parts
    history = []
    for f in range(0, frames, 2):
        a = x[f * HOP:f * HOP + SIZE]
        b = x[(f + 1) * HOP:(f + 1) * HOP + SIZE]
        b += [0.0] * (SIZE - len(b))
        spectrum = fft([complex(p * w, q * w) for p, q, w in zip(a, b, window)], plan)
        first, second = [0.0] * bins, [0.0] * bins
        for k in range(1, bins):
            u, v = spectrum[k], spectrum[SIZE - k].conjugate()
            first[k] = math.log1p(20 * abs(u + v) * 0.5)
            second[k] = math.log1p(20 * abs(u - v) * 0.5)
        for index, now in ((f, first), (f + 1, second)):
            history.append(now)
            if len(history) > 3:
                before = history.pop(0)
                if index < frames:
                    rise = [max(0.0, p - q) for p, q in zip(now, before)]
                    everything[index] = sum(rise)
                    bass[index] = sum(rise[1:low])
    return everything, bass


def sharpen(envelope, rate):
    """What stands out of its surroundings, scaled so that a typical peak is about 1."""
    half = int(0.2 * rate)
    total = [0.0]
    for v in envelope:
        total.append(total[-1] + v)
    n = len(envelope)
    out = []
    for i, v in enumerate(envelope):
        a, b = max(0, i - half), min(n, i + half + 1)
        out.append(max(0.0, v - (total[b] - total[a]) / (b - a)))
    top = sorted(out)[int(n * 0.98)] or 1.0
    return [min(v / top, 2.0) for v in out]


def at(envelope, position):
    i = int(position)
    if i < 0 or i + 1 >= len(envelope):
        return 0.0
    return envelope[i] + (envelope[i + 1] - envelope[i]) * (position - i)


def comb(envelope, period, phase, first=0.0, last=None):
    """Mean onset strength on the grid phase + k * period (in frames), between first and last."""
    last = len(envelope) if last is None else last
    k = math.ceil((first - phase) / period)
    total, count = 0.0, 0
    position = phase + k * period
    while position < last:
        total += at(envelope, position)
        count += 1
        position += period
    return total / max(count, 1)


def best_phase(envelope, period, first=0.0, last=None, step=1.0):
    scores = [(comb(envelope, period, i * step, first, last), i * step) for i in range(int(period / step) + 1)]
    return max(scores)


def tempo(envelope, rate, known, lowest, highest):
    """Period in frames and phase of the grid."""
    n = len(envelope)
    if known:
        guesses = [60.0 / known * rate]
    else:
        # Autocorrelation, its multiples counted in, with a gentle lean towards a walking tactus
        longest = int(60.0 / lowest * rate) * 4 + 2
        ac = [sum(p * q for p, q in zip(envelope, envelope[lag:])) / (n - lag) for lag in range(longest)]
        scored = []
        period = 60.0 / highest * rate
        while period <= 60.0 / lowest * rate:
            bpm = 60.0 * rate / period
            value = sum(at(ac, period * m) for m in (1, 2, 4)) * math.exp(-0.5 * (math.log2(bpm / 135.0) / 0.7) ** 2)
            scored.append((value, period))
            period += 0.25
        scored.sort(reverse=True)
        guesses = []
        for value, period in scored:
            if all(abs(period - g) > 0.04 * g for g in guesses):
                guesses.append(period)
            if len(guesses) == 3:
                break
    best = None
    for guess in guesses:
        for span, step in ((0.02, 0.001), (0.0012, 0.0001)):
            centre = best[1] if best and step < 0.001 else guess
            candidates = []
            for i in range(-int(span / step), int(span / step) + 1):
                period = centre * (1 + i * step)
                score, phase = best_phase(envelope, period, step=2.0)
                candidates.append((score, period, phase))
            top = max(candidates)
            if step >= 0.001 or top[0] > best[0]:
                best = top
        if "found" not in locals() or best[0] > found[0]:
            found = best
        best = None
    score, period, phase = found
    score, phase = max((comb(envelope, period, phase + d * 0.1), phase + d * 0.1) for d in range(-30, 31))
    return period, phase % period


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


def onsets(samples, rate):
    """Sharp rises of the signal's high-passed energy, in seconds: a second opinion on the beats which
    shares nothing with the envelope above."""
    hop = int(rate * 0.004)
    energy = []
    previous = 0.0
    for i in range(0, len(samples) - hop, hop):
        total = 0.0
        for v in samples[i:i + hop]:
            total += (v - 0.9 * previous) ** 2
            previous = v
        energy.append(math.log(total / hop + 1e-6))
    rise = [0.0] * len(energy)
    for i in range(3, len(energy)):
        rise[i] = max(0.0, energy[i] - (energy[i - 1] + energy[i - 2] + energy[i - 3]) / 3)
    strong = sorted(rise)[int(len(rise) * 0.93)]
    out = []
    for i in range(1, len(rise) - 1):
        if rise[i] >= strong and rise[i] > rise[i - 1] and rise[i] >= rise[i + 1]:
            out.append(i * hop / rate)
    return out


def local_tempo(beats):
    """Slowest and fastest tempo over any 16 beats."""
    found = [960.0 / (b - a) for a, b in zip(beats, beats[16:])]
    return min(found), max(found)


def alignment(beats, marks):
    """Of the beats which have an onset within 70 ms: the share, and the median and spread of its offset."""
    import bisect
    offsets = []
    for beat in beats:
        i = bisect.bisect(marks, beat)
        near = [marks[j] - beat for j in (i - 1, i) if 0 <= j < len(marks)]
        offset = min(near, key=abs, default=1.0)
        if abs(offset) <= 0.07:
            offsets.append(offset)
    if not offsets:
        return 0.0, 0.0, 0.0, 0.0
    offsets.sort()
    median = offsets[len(offsets) // 2]
    close = sum(abs(o - median) <= 0.03 for o in offsets) / len(beats)
    return len(offsets) / len(beats), median, sorted(abs(o - median) for o in offsets)[int(len(offsets) * 0.8)], close


def click_track(path, beats, downbeat, target):
    with wave.open(path, "rb") as f:
        params, rate, channels = f.getparams(), f.getframerate(), f.getnchannels()
        data = array.array("h", f.readframes(f.getnframes()))
    for i in range(len(data)):
        data[i] = data[i] >> 1
    for n, beat in enumerate(beats):
        pitch = 2200 if (n - downbeat) % 4 == 0 else 1200
        start = int(beat * rate)
        for k in range(int(0.025 * rate)):
            value = int(14000 * math.sin(2 * math.pi * pitch * k / rate) * (1 - k / (0.025 * rate)))
            for c in range(channels):
                j = (start + k) * channels + c
                if 0 <= j < len(data):
                    data[j] = max(-32768, min(32767, data[j] + value))
    with wave.open(target, "wb") as f:
        f.setparams(params)
        f.writeframes(data.tobytes())


def analyse(job):
    path, (known, lowest, highest), clicks = job
    samples, rate, duration = load(os.path.join(ROOT, path))
    frame_rate = rate / HOP
    raw, bass = flux(samples)
    # The bass carries the pulse: count it on top
    envelope = [a + 0.8 * b for a, b in zip(sharpen(raw, frame_rate), sharpen(bass, frame_rate))]
    low = sharpen(bass, frame_rate)
    period, phase = tempo(envelope, frame_rate, known, lowest, highest)
    if known:
        # the generated loops are exact: beat 0 is the first sample
        beats = [k * 60.0 / known for k in range(int(duration * known / 60.0 - 0.01) + 1)]
    else:
        frames = track_beats(envelope, period)
        beats = [max(0.0, f / frame_rate) for f in frames if -0.02 <= f / frame_rate < duration - 0.001]
        gaps = [b - a for a, b in zip(beats, beats[1:])]
        period = sorted(gaps)[len(gaps) // 2] * frame_rate
    # The loop: the gap from the last beat round to the first should be about a beat
    beat = period / frame_rate
    while len(beats) > 2 and duration - beats[-1] + beats[0] < 0.6 * beat:
        beats.pop()
    gap = duration - beats[-1] + beats[0]
    downbeat = 0
    if not known:
        strength = [sum(at(low, t * frame_rate) for t in beats[i::4]) for i in range(4)]
        downbeat = strength.index(max(strength))
    marks = onsets(samples, rate)
    share, median, spread, close = alignment(beats, marks)
    stats = {
        "bpm": 60.0 / beat,
        "range": local_tempo(beats),
        "loop_gap": gap / beat,
        "share": share, "median": median * 1000, "spread": spread * 1000, "close": close,
        # the same for a grid half a beat off, and for how far off the envelope's own grid is
        "off": alignment([t + beat / 2 for t in beats], marks)[3],
        "envelope_offset": known and ((phase / frame_rate + beat / 2) % beat - beat / 2) * 1000,
    }
    if clicks:
        name = os.path.splitext(os.path.basename(path))[0]
        click_track(os.path.join(ROOT, path), beats, downbeat, os.path.join(clicks, name + "_clicks.wav"))
    return path, {"duration": duration, "bpm": 60.0 / beat, "downbeat": downbeat + 1, "beats": beats}, stats


def entry(path, track):
    lines = ['\t["%s"] = {' % path,
             "\t\tbpm = %.3f, duration = %.4f, downbeat = %d," % (track["bpm"], track["duration"], track["downbeat"]),
             "\t\tbeats = {"]
    beats = ["%.3f" % b for b in track["beats"]]
    for i in range(0, len(beats), 14):
        lines.append("\t\t\t" + ", ".join(beats[i:i + 14]) + ",")
    lines += ["\t\t},", "\t},"]
    return "\n".join(lines)


def main():
    clicks = None
    if "--clicks" in sys.argv:
        clicks = os.path.abspath(sys.argv[sys.argv.index("--clicks") + 1])
        os.makedirs(clicks, exist_ok=True)
    old = {}
    if os.path.exists(OUT):
        text = open(OUT, encoding="utf-8").read()
        old = {m.group(1): m.group(0) for m in re.finditer(r'\t\["([^"]+)"\] = \{.*?\n\t\},', text, re.S)}
    jobs = [(path, spec, clicks) for path, spec in TRACKS.items() if os.path.exists(os.path.join(ROOT, path))]
    with ProcessPoolExecutor() as pool:
        for path, track, s in pool.map(analyse, jobs):
            old[path] = entry(path, track)
            print("%s: %.2f BPM, %d beats, %.1f to %.1f BPM over 16 beats, loop gap %.2f beats" % (
                path, s["bpm"], len(track["beats"]), s["range"][0], s["range"][1], s["loop_gap"]))
            print("    onsets within 70 ms of %d%% of beats (median %+.0f ms, 80%% within %.0f ms of it);"
                  " %d%% within 30 ms of the median, half a beat off: %d%%" % (
                      s["share"] * 100, s["median"], s["spread"], s["close"] * 100, s["off"] * 100))
            if s["envelope_offset"] is not None:
                print("    known tempo: the envelope's grid is %+.0f ms from the true one" % s["envelope_offset"])
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("-- Beat times (seconds) of the combat tracks, by path. Written by tools/gen_beatmaps.py.\n"
                "return {\n" + "\n".join(old[k] for k in sorted(old)) + "\n}\n")
    print("wrote " + OUT)


if __name__ == "__main__":
    main()
