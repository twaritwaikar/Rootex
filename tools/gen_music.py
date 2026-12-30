"""The victory music loop: physically modelled guitars and bass through a simulated amp, layered
drums, side-chained synths, mixed on stems and limited. Original compositions, standard library only.

Used by tools/gen_audio.py. Also: python tools/gen_music.py --preview out.wav (30 s of the victory loop).
Every stem is a loop: notes wrap round the end, and effects get a pre-roll taken from the end,
so that their tails carry over the seam.
"""
import math
import random
from array import array

RATE = 32000
TAU = 2.0 * math.pi
PREROLL = int(1.6 * RATE)


def hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def zeros(n):
    return [0.0] * n


# ---------------------------------------------------------------- processing
def biquad(data, kind, f, q=0.707, db=0.0):
    w = TAU * min(f, RATE * 0.45) / RATE
    cw, alpha = math.cos(w), math.sin(w) / (2 * q)
    a = 10 ** (db / 40)
    if kind == "low":
        b = ((1 - cw) / 2, 1 - cw, (1 - cw) / 2)
        den = (1 + alpha, -2 * cw, 1 - alpha)
    elif kind == "high":
        b = ((1 + cw) / 2, -(1 + cw), (1 + cw) / 2)
        den = (1 + alpha, -2 * cw, 1 - alpha)
    elif kind == "band":
        b = (alpha, 0.0, -alpha)
        den = (1 + alpha, -2 * cw, 1 - alpha)
    else:  # peak
        b = (1 + alpha * a, -2 * cw, 1 - alpha * a)
        den = (1 + alpha / a, -2 * cw, 1 - alpha / a)
    b0, b1, b2, a1, a2 = b[0] / den[0], b[1] / den[0], b[2] / den[0], den[1] / den[0], den[2] / den[0]
    out = zeros(len(data))
    x1 = x2 = y1 = y2 = 0.0
    for i, x in enumerate(data):
        y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2, x1, y2, y1 = x1, x, y1, y
        out[i] = y
    return out


def sweep_low(data, cutoffs, q=1.0):
    """Low pass whose cutoff is given per 64 samples by a function of the sample index."""
    out = zeros(len(data))
    x1 = x2 = y1 = y2 = 0.0
    for start in range(0, len(data), 64):
        w = TAU * min(cutoffs(start), RATE * 0.45) / RATE
        cw, alpha = math.cos(w), math.sin(w) / (2 * q)
        a0 = 1 + alpha
        b0, b1, a1, a2 = (1 - cw) / 2 / a0, (1 - cw) / a0, -2 * cw / a0, (1 - alpha) / a0
        for i in range(start, min(start + 64, len(data))):
            x = data[i]
            y = b0 * (x + x2) + b1 * x1 - a1 * y1 - a2 * y2
            x2, x1, y2, y1 = x1, x, y1, y
            out[i] = y
    return out


def saturate(data, amount, bias=0.0):
    """tanh clipping at twice the sample rate; a bias adds even harmonics, as a valve does."""
    tanh = math.tanh
    offset, previous = tanh(bias), 0.0
    out = zeros(len(data))
    for i, x in enumerate(data):
        half = 0.5 * (previous + x)
        out[i] = 0.5 * (tanh(amount * half + bias) + tanh(amount * x + bias)) - offset
        previous = x
    return out


def normalise(data, peak=1.0):
    top = max(map(abs, data)) or 1.0
    k = peak / top
    return [x * k for x in data]


def room(data, size=1.0, damp=0.4, spread=0, decay=0.78):
    """Wet signal only: early reflections into four damped combs and two all-passes."""
    n = len(data)
    total = zeros(n)
    for delay, gain in ((0.007, 0.5), (0.013, 0.38), (0.019, 0.3), (0.029, 0.22)):
        d = int(delay * size * RATE) + spread
        total[d:] = [t + x * gain for t, x in zip(total[d:], data)]
    for k, delay in enumerate((0.0297, 0.0371, 0.0411, 0.0437)):
        d = int(delay * size * RATE) + spread
        line, store, fb = zeros(d), 0.0, decay - 0.015 * k
        j = 0
        for i, x in enumerate(data):
            y = line[j]
            store = y * (1 - damp) + store * damp
            line[j] = x + store * fb
            total[i] += y * 0.22
            j += 1
            if j == d:
                j = 0
    for delay in (0.005, 0.0017):
        d = int(delay * RATE) + spread // 3
        line, j = zeros(d), 0
        for i, x in enumerate(total):
            y = line[j]
            v = x + y * 0.6
            line[j] = v
            total[i] = y - 0.6 * v
            j += 1
            if j == d:
                j = 0
    return total


def echo(data, seconds, feedback=0.35, level=0.3, tone=3000):
    d = int(seconds * RATE)
    wet = zeros(len(data))
    k = 1 - math.exp(-TAU * tone / RATE)
    store = 0.0
    for i in range(d, len(data)):
        store += k * (data[i - d] + wet[i - d] * feedback - store)
        wet[i] = store
    return [x + w * level for x, w in zip(data, wet)]


def vibrato(data, rate=5.6, depth=0.0009):
    d = depth * RATE
    out = zeros(len(data))
    for i in range(len(data)):
        at = i - d * (1 + math.sin(TAU * rate * i / RATE)) - 1
        if at >= 0:
            j = int(at)
            f = at - j
            out[i] = data[j] * (1 - f) + data[j + 1] * f
    return out


# ---------------------------------------------------------------- instruments
def string(freq, seconds, rng, t60=4.0, bright=0.8, damp=0.25, pick=0.17):
    """Karplus-Strong: a filtered noise pluck circulating in a delay line one period long."""
    n = int(seconds * RATE)
    period = RATE / freq
    size = int(period - damp - 0.2)
    frac = period - damp - size
    c = (1 - frac) / (1 + frac)
    burst, low = [], 0.0
    for _ in range(size):
        low += bright * (rng.uniform(-1, 1) - low)
        burst.append(low)
    offset = max(int(pick * size), 1)
    line = [burst[i] - burst[i - offset] for i in range(size)]
    mean = sum(line) / size
    line = [x - mean for x in line]
    g = 10 ** (-3.0 / (t60 * freq))
    out = zeros(n)
    previous = ap_x = ap_y = 0.0
    j = 0
    for i in range(n):
        x = line[j]
        out[i] = x
        low = g * ((1 - damp) * x + damp * previous)
        previous = x
        y = c * low + ap_x - c * ap_y
        ap_x, ap_y = low, y
        line[j] = y
        j += 1
        if j == size:
            j = 0
    fade = min(int(0.012 * RATE), n)
    for i in range(fade):
        out[n - 1 - i] *= i / fade
    return out


def crunch(di):
    x = biquad(di, "high", 120)
    x = saturate(biquad(x, "peak", 900, 0.8, 4), 2.6, 0.2)
    x = biquad(x, "low", 4800)
    return biquad(x, "high", 100)


def bass_rig(di):
    low = biquad(di, "low", 250)
    grit = biquad(saturate(biquad(di, "high", 250), 6, 0.2), "low", 2800)
    return biquad([a * 1.2 + b * 0.45 for a, b in zip(low, grit)], "high", 34)


def kick_hit(rng):
    n = int(0.34 * RATE)
    out, phase = zeros(n), 0.0
    for i in range(n):
        t = i / RATE
        phase += (47 + 130 * math.exp(-t * 38) + 60 * math.exp(-t * 9)) / RATE
        out[i] = math.sin(TAU * phase) * math.exp(-t * 9) * min(1.0, (n - i) / 400)
    click = biquad([rng.uniform(-1, 1) * math.exp(-i / RATE * 420) for i in range(n)], "band", 3600, 0.8)
    return normalise([math.tanh(2.6 * a + 1.3 * b) for a, b in zip(out, click)])


def snare_hit(rng):
    n = int(0.42 * RATE)
    noise = [rng.uniform(-1, 1) for _ in range(n)]
    wires = biquad(biquad(noise, "high", 1400), "low", 9000)
    crack = biquad(noise, "band", 3800, 0.9)
    out = zeros(n)
    for i in range(n):
        t = i / RATE
        body = math.sin(TAU * (188 * t + 1.3 * (1 - math.exp(-t * 60)))) * math.exp(-t * 19)
        body += 0.6 * math.sin(TAU * 332 * t) * math.exp(-t * 26)
        tail = wires[i] * (0.75 * math.exp(-t * 13) + 0.25 * math.exp(-t * 6))
        out[i] = math.tanh(2.2 * (body * 0.9 + tail * 0.9 + crack[i] * math.exp(-t * 60) * 1.5)) * min(1.0, (n - i) / 500)
    return normalise(out)


def tom_hit(rng, f):
    n = int(0.55 * RATE)
    out, phase = zeros(n), 0.0
    stick = biquad([rng.uniform(-1, 1) for _ in range(n)], "band", 1800, 0.8)
    for i in range(n):
        t = i / RATE
        phase += f * (1 + 0.7 * math.exp(-t * 25)) / RATE
        out[i] = (math.sin(TAU * phase) + 0.35 * math.sin(TAU * phase * 1.59) * math.exp(-t * 14)) * math.exp(-t * 7.5)
        out[i] = math.tanh(1.8 * (out[i] + stick[i] * math.exp(-t * 45) * 1.5)) * min(1.0, (n - i) / 700)
    return normalise(out)


def metal(rng, seconds, decay, high, partials=14, low=320, top=900):
    """Cymbals: clashing square waves and noise, high passed."""
    n = int(seconds * RATE)
    out = [rng.uniform(-1, 1) * 1.6 for _ in range(n)]
    for _ in range(partials):
        step, p = rng.uniform(low, top) * rng.choice((1, 2.3, 3.7, 5.1)) / RATE, rng.random()
        for i in range(n):
            p += step
            out[i] += 0.35 if p % 1.0 < 0.5 else -0.35
    out = biquad(biquad(out, "high", high), "high", high * 0.8)
    out = biquad(out, "low", 12500)
    k = math.exp(-decay / RATE)
    level = 1.0
    for i in range(n):
        out[i] *= level * min(1.0, i / 24, (n - i) / 600)
        level *= k
    return normalise(out)


def supersaw(midi, seconds, rng, voices=7, spread=0.011, attack=0.005, release=0.05):
    n = int(seconds * RATE)
    out = zeros(n)
    base = hz(midi) / RATE
    for v in range(voices):
        step = base * (1 + spread * (v / max(voices - 1, 1) * 2 - 1))
        p = rng.random()
        for i in range(n):
            p += step
            if p >= 1:
                p -= 1
            y = 2 * p - 1
            if p < step:
                t = p / step
                y -= t + t - t * t - 1
            elif p > 1 - step:
                t = (p - 1) / step
                y -= t * t + t + t + 1
            out[i] += y
    a, r = max(int(attack * RATE), 1), max(int(release * RATE), 1)
    for i in range(n):
        out[i] *= min(1.0, i / a, (n - i) / r) / voices
    return out


# ---------------------------------------------------------------- the song
class Song:
    """Stems of one loop. Positions are (bar, 16th step), and a step past 15 runs into the next bar."""

    def __init__(self, bpm, bars, seed):
        self.step = 60.0 / bpm / 4
        self.bars = bars
        self.n = int(self.step * 16 * bars * RATE)
        self.rng = random.Random(seed)
        self.seed = seed
        self.stems = {}
        self.cache = {}
        self.kicks = []

    def seconds(self, steps):
        return steps * self.step

    def stem(self, name):
        if name not in self.stems:
            self.stems[name] = zeros(self.n)
        return self.stems[name]

    def put(self, stem, data, bar, step, level=1.0, late=0.0):
        out, n = self.stem(stem), self.n
        at = int(((bar * 16 + step) * self.step + late) * RATE) % n
        first = min(len(data), n - at)
        out[at:at + first] = [a + b * level for a, b in zip(out[at:at + first], data)]
        if first < len(data):
            rest = min(len(data) - first, n)
            out[:rest] = [a + b * level for a, b in zip(out[:rest], data[first:first + rest])]

    def cached(self, key, build):
        if key not in self.cache:
            self.cache[key] = build()
        return self.cache[key]

    def note(self, key, midi, seconds, **kind):
        """One of three takes of a string, so that repeats don't sound like a machine gun."""
        take = self.rng.randrange(3)
        full = (key, midi, round(seconds, 3), take, tuple(sorted(kind.items())))
        return self.cached(full, lambda: string(hz(midi), seconds, random.Random("%s %s" % (self.seed, full)), **kind))

    # Guitars: two separate takes, hard left and hard right
    def power(self, bar, step, root, steps, mute=False, level=1.0, stem="gtr"):
        for side in ("L", "R"):
            late = self.rng.uniform(0, 0.009)
            notes = (root, root + 7, root + 12)
            for k, midi in enumerate(notes[:2] if mute else notes):
                if mute:
                    data = self.note(stem + side, midi, self.seconds(min(steps, 2)) + 0.03,
                                     t60=0.22, bright=0.5, damp=0.5, pick=0.13)
                else:
                    data = self.note(stem + side, midi, self.seconds(steps) + 0.02,
                                     t60=6.0, bright=0.85, damp=0.18, pick=0.16)
                self.put(stem + side, data, bar, step, level * (1.0 if k == 0 else 0.75), late + k * 0.004)

    def lead(self, bar, step, midi, steps, level=1.0, stem="lead"):
        data = self.note(stem, midi, self.seconds(steps) + 0.03, t60=8.0, bright=0.95, damp=0.12, pick=0.22)
        self.put(stem, data, bar, step, level)

    def bass(self, bar, step, midi, steps, level=1.0):
        seconds = self.seconds(steps)
        data = self.note("bass", midi, seconds, t60=2.2, bright=0.45, damp=0.3, pick=0.25)
        self.put("bass", data, bar, step, level * 0.8)

        def sub():
            n = int(seconds * RATE)
            w = TAU * hz(midi) / RATE
            return [math.sin(w * i) * min(1.0, i / 160, (n - i) / 400) for i in range(n)]
        self.put("bass", self.cached(("sub", midi, steps), sub), bar, step, level * 0.45)

    # Drums
    def kit(self, name, take):
        rng = random.Random("%s %s %d" % (self.seed, name, take))
        build = {
            "kick": lambda: kick_hit(rng),
            "snare": lambda: snare_hit(rng),
            "hat": lambda: metal(rng, 0.07, 90, 7200, 8),
            "open": lambda: metal(rng, 0.3, 13, 6500, 10),
            "crash": lambda: metal(rng, 2.0, 2.4, 3200, 18, 260, 800),
            "ride": lambda: metal(rng, 0.7, 7, 4800, 8, 600, 700),
            "tom1": lambda: tom_hit(rng, 165),
            "tom2": lambda: tom_hit(rng, 120),
            "tom3": lambda: tom_hit(rng, 82),
            "rim": lambda: normalise(biquad([rng.uniform(-1, 1) * math.exp(-i / RATE * 130) for i in range(2400)],
                                            "band", 1900, 3)),
        }[name]
        return self.cached(("kit", name, take), build)

    def hit(self, name, bar, step, level=1.0):
        levels = {"kick": 1.0, "snare": 0.95, "hat": 0.2, "open": 0.24, "crash": 0.42, "ride": 0.2,
                  "tom1": 0.75, "tom2": 0.8, "tom3": 0.9, "rim": 0.4}
        if name == "kick":
            self.kicks.append((bar * 16 + step) * self.step)
        stem = "cym" if name in ("hat", "open", "crash", "ride") else "drums"
        self.put(stem, self.kit(name, self.rng.randrange(3)), bar, step,
                 levels[name] * level * self.rng.uniform(0.92, 1.0))

    def beat(self, bar, kicks, snares=(4, 12), hats=2, cymbal="hat", level=1.0):
        for k in kicks:
            self.hit("kick", bar, k, level)
        for s in snares:
            self.hit("snare", bar, s, level)
        for h in range(0, 16, hats):
            self.hit(cymbal, bar, h, level * (1.0 if h % 4 == 0 else 0.65))

    def fill(self, bar, start=8):
        order = ["snare", "snare", "tom1", "tom1", "tom2", "tom2", "tom3", "tom3"]
        for i, step in enumerate(range(start, 16)):
            self.hit(order[i * len(order) // (16 - start)], bar, step, 0.65 + 0.35 * i / (16 - start))
            if step % 2 == 0:
                self.hit("kick", bar, step, 0.8)

    # Synths and effects
    def synth(self, bar, step, midi, steps, level=1.0, stem="synth", bright=5000, attack=0.005):
        key = ("saw", midi, steps, attack)
        data = self.cached(key, lambda: supersaw(midi, self.seconds(steps), random.Random("%s %s" % (self.seed, key)),
                                                 attack=attack, release=min(0.3, self.seconds(steps) * 0.3)))
        data = self.cached(key + (bright,), lambda: biquad(data, "low", bright))
        self.put(stem, data, bar, step, level)

    def pluck(self, bar, step, midi, level=1.0, stem="arp"):
        def build():
            raw = supersaw(midi, self.seconds(2), random.Random(midi), voices=3, spread=0.006)
            out = sweep_low(raw, lambda i: 500 + 5500 * math.exp(-i / RATE * 22), 2.5)
            return [x * math.exp(-i / RATE * 9) for i, x in enumerate(out)]
        self.put(stem, self.cached(("pluck", midi), build), bar, step, level)

    def impact(self, bar, level=1.0):
        def build():
            rng = random.Random(3)
            n = int(1.6 * RATE)
            out, phase = zeros(n), 0.0
            noise = sweep_low([rng.uniform(-1, 1) for _ in range(n)], lambda i: 120 + 6000 * math.exp(-i / RATE * 9))
            for i in range(n):
                t = i / RATE
                phase += (34 + 60 * math.exp(-t * 5)) / RATE
                out[i] = math.tanh(2.5 * math.sin(TAU * phase) * math.exp(-t * 2.6) + noise[i] * math.exp(-t * 4))
                out[i] *= min(1.0, (n - i) / 3000)
            return out
        self.put("fx", self.cached("impact", build), bar, 0, level)

    # ------------------------------------------------------------ mixing
    def pumping(self, depth):
        """Gain curve which ducks on every kick."""
        out = [1.0] * self.n
        length = int(self.step * 3.2 * RATE)
        shape = [1 - depth * (1 - min(i / length, 1.0)) ** 2 for i in range(length)]
        for t in self.kicks:
            at = int(t * RATE) % self.n
            for i in range(length):
                j = (at + i) % self.n
                out[j] = min(out[j], shape[i])
        return out

    def looped(self, data, process):
        return process(data[-PREROLL:] + data)[PREROLL:]

    def mixdown(self, settings, rms_db, pump=0.55):
        """settings: stem -> (level in dB RMS while playing, processing, pan, room send, side-chain depth)."""
        left, right, send = zeros(self.n), zeros(self.n), zeros(self.n)
        duck = self.pumping(pump)
        for name, (level, process, pan, wet, chain) in settings.items():
            if name not in self.stems:
                continue
            data = self.stems[name]
            if process:
                data = self.looped(data, process)
            gain = 10 ** (level / 20) / active_rms(data)
            l, r = gain * min(1 - pan, 1), gain * min(1 + pan, 1)
            if chain:
                data = [x * (1 - chain * (1 - d)) for x, d in zip(data, duck)]
            left = [a + x * l for a, x in zip(left, data)]
            right = [a + x * r for a, x in zip(right, data)]
            if wet:
                send = [a + x * gain * wet for a, x in zip(send, data)]
        for channel, spread in ((left, 0), (right, 43)):
            tail = self.looped(send, lambda d, s=spread: room(biquad(d, "high", 220), 1.1, 0.35, s))
            channel[:] = [a + b * 0.8 for a, b in zip(channel, tail)]
        left = self.looped(left, lambda d: biquad(biquad(d, "high", 30), "peak", 300, 0.8, -2))
        right = self.looped(right, lambda d: biquad(biquad(d, "high", 30), "peak", 300, 0.8, -2))
        return master(left, right, rms_db)


def active_rms(data):
    """RMS over the 50 ms windows which are not silent."""
    size = RATE // 20
    powers = [sum(x * x for x in data[i:i + size]) / size for i in range(0, len(data) - size + 1, size)]
    top = max(powers)
    loud = [p for p in powers if p > top * 0.02]
    return math.sqrt(sum(loud) / len(loud)) or 1e-9


def master(left, right, rms_db, ceiling=0.89):
    """Glue saturation and a look-ahead limiter, at the requested loudness."""
    rms = math.sqrt((sum(x * x for x in left) + sum(x * x for x in right)) / (2 * len(left)))
    k = 10 ** (rms_db / 20) / rms * 1.08
    tanh = math.tanh
    # Transparent for quiet material, rounds off the drum peaks
    left = [1.0 * tanh(x * k) for x in left]
    right = [1.0 * tanh(x * k) for x in right]
    block, n = 48, len(left)
    peaks = [max(max(map(abs, left[i:i + block])), max(map(abs, right[i:i + block]))) for i in range(0, n, block)]
    count = len(peaks)
    need = [min(1.0, ceiling / max(p, 1e-9)) for p in peaks]
    gains, g = zeros(count), 1.0
    for pass_ in range(2):  # the second starts where the loop ends
        for b in range(count):
            target = min(need[b - 1], need[b], need[(b + 1) % count], need[(b + 2) % count])
            g = target if target < g else g + (target - g) * 0.04
            gains[b] = g
    for b in range(count):
        g0, g1 = gains[b - 1], gains[b]
        end = min((b + 1) * block, n)
        for i in range(b * block, end):
            f = (i - b * block) / block
            g = g0 + (g1 - g0) * f
            left[i] = max(-ceiling, min(ceiling, left[i] * g))
            right[i] = max(-ceiling, min(ceiling, right[i] * g))
    return left, right


# ---------------------------------------------------------------- the victory loop
def music_victory():
    """132 bpm, D major. Crunch chords, a singing lead, a four-on-the-floor bounce."""
    s = Song(132, 16, "victory")
    chords = [50, 45, 47, 43] * 4
    voicing = {50: (62, 66, 69), 45: (61, 64, 69), 47: (62, 66, 71), 43: (62, 67, 71)}
    melody = [
        [(0, 78, 4), (4, 81, 4), (8, 86, 8)], [(0, 85, 6), (6, 81, 4), (10, 76, 6)],
        [(0, 78, 4), (4, 83, 4), (8, 86, 4), (12, 85, 4)], [(0, 83, 8), (8, 79, 4), (12, 81, 4)],
        [(0, 78, 4), (4, 81, 4), (8, 90, 8)], [(0, 88, 6), (6, 85, 4), (10, 81, 6)],
        [(0, 86, 4), (4, 83, 4), (8, 90, 4), (12, 88, 4)], [(0, 86, 8), (8, 85, 8)],
    ]
    for bar, root in enumerate(chords):
        for step, steps in ((0, 3), (3, 3), (6, 4), (10, 2), (12, 4)):
            s.power(bar, step, root, steps, step == 10, stem="crunch")
        for step in range(0, 16, 2):
            s.bass(bar, step, root - 12 + (12 if step in (6, 14) else 0), 2)
        s.beat(bar, (0, 4, 8, 12), cymbal="open" if bar >= 8 else "hat", level=0.9)
        for k, step in enumerate(range(2, 16, 4)):
            for midi in voicing[root]:
                s.synth(bar, step, midi, 2, 0.8, bright=5000)
        for k in range(16):
            s.pluck(bar, k, voicing[root][k % 3] + 12, 0.8)
        for step, midi, steps in melody[bar % 8]:
            if bar >= 4:
                s.lead(bar, step, midi - 12, steps)
    for bar in (0, 8):
        s.hit("crash", bar, 0)
    s.impact(0, 0.6)
    s.fill(7, 12)
    s.fill(15)
    settings = {
        "drums": (-15, None, 0.0, 0.3, 0),
        "cym": (-25, None, 0.15, 0.12, 0),
        "crunchL": (-22, crunch, -0.8, 0.12, 0.2),
        "crunchR": (-22, crunch, 0.8, 0.12, 0.2),
        "bass": (-17, bass_rig, 0.0, 0.0, 0.45),
        "lead": (-19, lambda d: echo(vibrato(crunch(d)), s.step * 3, 0.35, 0.3, 3500), 0.05, 0.3, 0),
        "synth": (-22, lambda d: biquad(d, "high", 300), 0.0, 0.3, 0.8),
        "arp": (-26, lambda d: echo(d, s.step * 3, 0.35, 0.4, 3000), 0.25, 0.3, 0.5),
        "fx": (-24, None, 0.0, 0.3, 0),
    }
    return s.mixdown(settings, -14.0, 0.5)


# name -> builder. Loudness is set inside each.
MUSIC = {"victory": music_victory}


def write_preview(source, target, start=6.0, seconds=30.0):
    """A stretch of a finished loop, with faded ends."""
    import wave
    with wave.open(source, "rb") as f:
        params, rate = f.getparams(), f.getframerate()
        f.setpos(int(start * rate))
        data = array("h", f.readframes(int(seconds * rate)))
    frames = len(data) // 2
    edge = int(0.4 * rate)
    for i in range(edge):
        for k in (2 * i, 2 * i + 1):
            data[k] = int(data[k] * i / edge)
            j = len(data) - 1 - k
            data[j] = int(data[j] * i / edge)
    with wave.open(target, "wb") as f:
        f.setparams(params)
        f.setnframes(frames)
        f.writeframes(data.tobytes())


if __name__ == "__main__":
    import os
    import sys
    if len(sys.argv) == 3 and sys.argv[1] == "--preview":
        root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
        write_preview(os.path.join(root, "game", "stealth", "audio", "music_victory.wav"), sys.argv[2])
    else:
        print(__doc__)
