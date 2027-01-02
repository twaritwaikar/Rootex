"""Synthesises every sound effect and (through gen_music.py) music loop of the stealth game into game/stealth/audio.

Everything is generated here from oscillators and noise (standard library only, fixed seeds).
Run from anywhere: python tools/gen_audio.py [name ...]
All files are 16 bit stereo: OpenAL never spatialises stereo buffers, so no listener is needed.
"""
import array
import functools
import math
import os
import random
import sys
import wave

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_music

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT = os.path.join(ROOT, "game", "stealth", "audio")
RATE = 32000
TAU = 2.0 * math.pi
rng = random.Random(1)


# ---------------------------------------------------------------- building blocks
def length(seconds):
    return int(seconds * RATE)


def curve(value, n):
    """A constant, a (start, end) exponential sweep, or a list of (position, value) points."""
    if isinstance(value, (int, float)):
        return [value] * n
    if isinstance(value, tuple):
        a, b = value
        return [a * (b / a) ** (i / max(n - 1, 1)) for i in range(n)]
    out, j = [], 0
    for i in range(n):
        p = i / max(n - 1, 1)
        while j + 2 < len(value) and p > value[j + 1][0]:
            j += 1
        (p0, v0), (p1, v1) = value[j], value[j + 1]
        out.append(v0 + (v1 - v0) * min(max((p - p0) / (p1 - p0), 0), 1))
    return out


def blep(t, dt):
    if t < dt:
        t /= dt
        return t + t - t * t - 1
    if t > 1 - dt:
        t = (t - 1) / dt
        return t * t + t + t + 1
    return 0.0


def osc(freq, seconds, shape="sine", phase=0.0, vibrato=0.0, rate=5.0):
    n = length(seconds)
    f = curve(freq, n)
    out = [0.0] * n
    p = phase
    for i in range(n):
        step = f[i] / RATE
        if vibrato:
            step *= 1 + vibrato * math.sin(TAU * rate * i / RATE)
        p = (p + step) % 1.0
        if shape == "sine":
            out[i] = math.sin(TAU * p)
        elif shape == "saw":
            out[i] = 2 * p - 1 - blep(p, step)
        elif shape == "square":
            out[i] = (1.0 if p < 0.5 else -1.0) + blep(p, step) - blep((p + 0.5) % 1.0, step)
        else:  # triangle
            out[i] = 4 * abs(p - 0.5) - 1
    return out


def noise(seconds):
    return [rng.uniform(-1, 1) for _ in range(length(seconds))]


def filt(data, kind, cutoff, q=0.707):
    """Biquad low, high or band pass. The cutoff may sweep."""
    n = len(data)
    cuts = curve(cutoff, n)
    out = [0.0] * n
    x1 = x2 = y1 = y2 = 0.0
    for i in range(n):
        if i % 32 == 0:
            w = TAU * min(max(cuts[i], 20), RATE * 0.45) / RATE
            cw, alpha = math.cos(w), math.sin(w) / (2 * q)
            if kind == "low":
                b0, b1, b2 = (1 - cw) / 2, 1 - cw, (1 - cw) / 2
            elif kind == "high":
                b0, b1, b2 = (1 + cw) / 2, -(1 + cw), (1 + cw) / 2
            else:
                b0, b1, b2 = alpha, 0.0, -alpha
            a0, a1, a2 = 1 + alpha, -2 * cw, 1 - alpha
            b0, b1, b2, a1, a2 = b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0
        x = data[i]
        y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2, x1, y2, y1 = x1, x, y1, y
        out[i] = y
    return out


def env(data, attack=0.002, decay=None, hold=0.0, release=0.01):
    """Linear attack, then an exponential decay (time to -60 dB), and a release at the very end."""
    n = len(data)
    a, h, r = max(length(attack), 1), length(hold), max(length(release), 1)
    k = math.exp(-6.9 / length(decay)) if decay else 1.0
    out, level = [0.0] * n, 1.0
    for i in range(n):
        g = i / a if i < a else level
        if i >= a + h:
            level *= k
        if i > n - r:
            g *= (n - i) / r
        out[i] = data[i] * g
    return out


def drive(data, amount):
    norm = math.tanh(amount)
    return [math.tanh(amount * x) / norm for x in data]


def gain(data, g):
    return [x * g for x in data]


def mix(*parts):
    """Each part is (data, level) or (data, level, start seconds)."""
    n = max(length(p[2] if len(p) > 2 else 0) + len(p[0]) for p in parts)
    out = [0.0] * n
    for p in parts:
        at = length(p[2] if len(p) > 2 else 0)
        for i, x in enumerate(p[0]):
            out[at + i] += x * p[1]
    return out


def reverb(data, wet=0.25, size=1.0, damp=0.35, tail=0.3, spread=0):
    """A small Schroeder reverb."""
    n = len(data) + length(tail)
    src = data + [0.0] * (n - len(data))
    total = [0.0] * n
    for delay, feedback in ((0.0297, 0.77), (0.0371, 0.75), (0.0411, 0.73), (0.0437, 0.71)):
        d = int(delay * size * RATE) + spread
        line, store = [0.0] * d, 0.0
        for i in range(n):
            j = i % d
            y = line[j]
            store = y * (1 - damp) + store * damp
            line[j] = src[i] + store * feedback
            total[i] += y * 0.25
    for delay in (0.005, 0.0017):
        d = int(delay * RATE) + spread // 3
        line = [0.0] * d
        for i in range(n):
            j = i % d
            y = line[j]
            x = total[i] + y * 0.6
            line[j] = x
            total[i] = y - 0.6 * x
    return [s + t * wet for s, t in zip(src, total)]


def stereo(data, wet=0.18, size=1.0, tail=0.25):
    return (reverb(data, wet, size, tail=tail), reverb(data, wet, size, tail=tail, spread=37))


def chime(freq, seconds, partials, decay):
    """Inharmonic partials, for metal and glass."""
    parts = []
    for i, (ratio, level) in enumerate(partials):
        parts.append((env(osc(freq * ratio, seconds, phase=rng.random()), 0.001, decay / (1 + i * 0.35)), level))
    return mix(*parts)


def note(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


# ---------------------------------------------------------------- effects
def thump(f0, f1, seconds, decay, punch=2.0):
    return drive(env(osc((f0, f1), seconds), 0.001, decay), punch)


def burst(seconds, kind, cutoff, decay, attack=0.001, q=0.8):
    return env(filt(noise(seconds), kind, cutoff, q), attack, decay)


def whoosh(seconds, points, peak=0.5, q=2.0):
    n = filt(noise(seconds), "band", points, q)
    shape = curve([(0, 0), (peak, 1), (1, 0)], len(n))
    return [x * s * s for x, s in zip(n, shape)]


# Menus and dialogue are iron: shackles, chain links and small plates
IRON = ((1.0, 1.0), (1.47, 0.8), (2.09, 0.6), (2.56, 0.5), (3.41, 0.35), (4.73, 0.2))


def clink(freq, decay, hit=0.5):
    ring = chime(freq, decay + 0.02, IRON, decay)
    return mix((ring, 0.5), (burst(0.012, "high", 3500, 0.01), hit))


def rattle(count, spread, low, high, decay):
    """Loose links knocking together."""
    return mix(*[(clink(rng.uniform(low, high), decay, 0.3), rng.uniform(0.35, 0.9), i * spread / count + rng.uniform(0, 0.008))
                 for i in range(count)])


def fx_chain():
    """A length of chain run over iron: the start menu moving."""
    return stereo(mix((rattle(14, 0.5, 900, 2300, 0.07), 0.8), (burst(0.4, "band", 2600, 0.2, q=1.4), 0.15)), 0.18, size=1.1, tail=0.3)


def fx_iron():
    """A heavy gate striking home, links settling after it."""
    return stereo(mix((thump(150, 42, 0.7, 0.4), 0.9), (clink(230, 0.9, 0.9), 0.8), (clink(345, 0.6, 0.2), 0.35),
                      (rattle(9, 0.35, 700, 1500, 0.09), 0.35, 0.09)), 0.3, size=1.4, tail=0.7)


def fx_ui_move():
    return stereo(clink(2100, 0.05, 0.6), 0.05, tail=0.05)


def fx_ui_select():
    return stereo(mix((clink(820, 0.22), 1), (clink(1230, 0.16), 0.6, 0.035), (thump(180, 90, 0.08, 0.07), 0.7)), 0.16)


def fx_ui_back():
    return stereo(mix((clink(980, 0.1), 0.8), (clink(620, 0.14), 0.8, 0.05)), 0.1, tail=0.1)


def fx_dialogue_next():
    return stereo(mix((clink(1650, 0.07, 0.7), 0.8), (clink(2350, 0.05, 0.4), 0.5, 0.028)), 0.08, tail=0.08)


def fx_dialogue_tick():
    return stereo(mix((clink(3100, 0.022, 0.5), 0.5), (thump(420, 260, 0.02, 0.018), 0.5)), 0.03, tail=0.03)


def fx_dialogue_speaker():
    return stereo(mix((rattle(7, 0.2, 900, 2600, 0.07), 0.8), (clink(540, 0.3), 0.9, 0.19),
                      (thump(150, 70, 0.1, 0.09), 0.6, 0.19)), 0.18, tail=0.25)


def fx_swing(v):
    top = 2600 + v * 500
    return stereo(mix((whoosh(0.28, [(0, 350), (0.55, top), (1, 700)], 0.55, 1.6), 1),
                      (whoosh(0.28, [(0, 200), (0.6, top * 0.4), (1, 300)], 0.6, 1.0), 0.5)), 0.08, tail=0.1)


def fx_swoosh(rally):
    """A parried blow on its way back, by how many times it has been parried: the beats of air come quicker and
    higher with each. Longer than any flight: the game fades it out as the blow arrives."""
    rate, low = (3.0, 4.6, 6.4, 8.4, 10.6)[rally - 1], 420 * 1.28 ** (rally - 1)
    seconds, beat = 1.2, 1 / rate
    out = []
    while len(out) < length(seconds):
        out += whoosh(beat, [(0, low), (0.6, low * 3.4), (1, low * 1.3)], 0.55, 1.8)
    out = out[:length(seconds)]
    body = filt(noise(seconds), "band", low * 1.5, 1.2)
    return stereo(env(mix((out, 1), (body, 0.12)), 0.03, None, 0.0, 0.05), 0.08, tail=0.05)


def fx_hit_light(v):
    return stereo(drive(mix((thump(230 - v * 25, 60, 0.16, 0.13, 2.5), 0.9),
                      (burst(0.08, "band", 1900 + v * 350, 0.06, q=0.9), 1.1),
                      (burst(0.012, "high", 3500, 0.01), 0.5)), 2.0), 0.12, tail=0.15)


def fx_hit_heavy(v):
    return stereo(drive(mix((thump(170 - v * 20, 36, 0.45, 0.4, 3.0), 1.0),
                            (burst(0.22, "low", (3500, 250), 0.18), 0.9),
                            (burst(0.05, "band", 2400, 0.04), 0.8)), 1.6), 0.2, 1.3, 0.3)


def fx_crit():
    ring = chime(1180, 0.6, [(1, 1), (1.51, 0.6), (2.37, 0.4), (3.9, 0.2)], 0.5)
    return stereo(drive(mix((thump(200, 34, 0.55, 0.45, 3.5), 1.0),
                            (burst(0.14, "band", 3000, 0.1), 0.9),
                            (whoosh(0.16, [(0, 800), (1, 6000)], 0.9), 0.6),
                            (ring, 0.28, 0.02),
                            (thump(120, 40, 0.3, 0.25), 0.6, 0.09)), 1.5), 0.25, 1.4, 0.5)


def shards(count, seconds, low, high):
    parts = []
    for _ in range(count):
        at = seconds * rng.random() ** 2
        f = rng.uniform(low, high)
        parts.append((chime(f, 0.12, [(1, 1), (1.73, 0.5)], rng.uniform(0.04, 0.1)), rng.uniform(0.15, 0.5), at))
    return mix(*parts)


def fx_break():
    return stereo(drive(mix((thump(150, 30, 0.7, 0.6, 4.0), 1.0),
                            (burst(0.3, "high", 1800, 0.22), 0.7),
                            (shards(34, 0.45, 1800, 6500), 0.55, 0.01),
                            (env(osc((900, 90), 0.45, "saw"), 0.001, 0.4), 0.2),
                            (thump(90, 32, 0.5, 0.45), 0.7, 0.14)), 1.5), 0.3, 1.6, 0.7)


def fx_parry():
    ring = chime(1760, 0.8, [(1, 1), (1.34, 0.7), (2.09, 0.55), (2.76, 0.35), (3.52, 0.2)], 0.65)
    clang = mix((ring, 0.7), (burst(0.08, "high", 2500, 0.06), 0.9), (thump(320, 110, 0.18, 0.15, 3.0), 0.9))
    return stereo(mix((drive(clang, 2.2), 1.0), (whoosh(0.3, [(0, 3000), (1, 7000)], 0.2, 3), 0.35)), 0.25, 1.2, 0.4)


def fx_perfect():
    parts = [(chime(note(m), 0.6, [(1, 1), (2.01, 0.35), (3.02, 0.15)], 0.5), 0.35, i * 0.04)
             for i, m in enumerate((84, 88, 91, 96))]
    parts.append((whoosh(0.35, [(0, 2000), (1, 9000)], 0.6, 2), 0.3))
    return stereo(mix(*parts), 0.3, 1.3, 0.4)


def fx_dodge():
    return stereo(mix((whoosh(0.32, [(0, 2600), (0.4, 900), (1, 300)], 0.3, 1.4), 1.2),
                      (env(osc((520, 210), 0.22), 0.02, 0.2), 0.25)), 0.15, tail=0.2)


def fx_hurt():
    voice = filt(env(drive(osc((190, 105), 0.3, "saw"), 1.5), 0.01, 0.28), "low", 1100, 1.6)
    return stereo(mix((thump(140, 45, 0.3, 0.25, 3.0), 1.0), (voice, 0.55, 0.01),
                      (burst(0.12, "low", 1400, 0.1), 0.8)), 0.12, tail=0.2)


def fx_spell():
    parts = [(env(osc([(0, note(m) * 0.5), (0.45, note(m)), (1, note(m))], 0.85, "triangle", vibrato=0.012, rate=9),
                  0.12, 0.8), 0.25) for m in (62, 69, 74, 77)]
    parts.append((whoosh(0.8, [(0, 300), (0.7, 5000), (1, 2000)], 0.55, 3), 0.7))
    parts.append((shards(22, 0.6, 2200, 5200), 0.25, 0.2))
    return stereo(mix(*parts), 0.4, 1.7, 0.6)


def fx_snuff():
    air = env(filt(noise(0.55), "low", (7000, 180), 1.2), 0.005, 0.5)
    return stereo(mix((air, 1.0), (env(osc((700, 55), 0.5), 0.005, 0.45), 0.6),
                      (thump(90, 40, 0.3, 0.25), 0.6, 0.22)), 0.3, 1.5, 0.45)


def fx_heal():
    parts = [(env(mix((osc(note(m), 0.7), 1), (osc(note(m) * 2.003, 0.7), 0.3)), 0.02, 0.6), 0.35, i * 0.09)
             for i, m in enumerate((72, 76, 79, 83, 88))]
    parts.append((whoosh(0.8, [(0, 1500), (1, 6000)], 0.6, 2), 0.2))
    return stereo(mix(*parts), 0.45, 1.6, 0.6)


def fx_eclipse():
    low = mix(*[(osc([(0, f), (0.7, f * 2.2), (1, f * 0.5)], 1.6, "saw"), 0.3) for f in (41.2, 41.6, 61.9)])
    low = env(filt(low, "low", [(0, 150), (0.68, 2400), (1, 200)], 1.3), 0.5, release=0.3)
    swell = whoosh(1.15, [(0, 200), (1, 6000)], 0.97, 1.5)
    boom = drive(mix((thump(110, 27, 1.1, 1.0, 4.0), 1), (burst(0.5, "low", (4000, 150), 0.4), 0.8)), 1.5)
    return stereo(mix((low, 0.55), (swell, 0.6), (boom, 1.0, 1.1),
                      (chime(233, 1.0, [(1, 1), (1.41, 0.7), (2.83, 0.3)], 0.9), 0.25, 1.1)), 0.35, 2.0, 0.8)


def stab(midis, seconds, cutoff=(5000, 900), decay=None):
    """A brass-like chord."""
    parts = []
    for m in midis:
        for detune in (0.996, 1.004):
            parts.append((osc(note(m) * detune, seconds, "saw", phase=rng.random()), 0.5 / len(midis)))
    body = filt(mix(*parts), "low", cutoff, 1.1)
    return drive(env(body, 0.012, decay or seconds * 1.4, release=0.04), 1.6)


def fx_ambush():
    return stereo(mix((whoosh(0.22, [(0, 400), (1, 7000)], 0.95), 0.8),
                      (stab((50, 62, 65, 69), 0.55), 1.0, 0.18), (stab((74, 77), 0.4), 0.35, 0.18),
                      (thump(150, 36, 0.5, 0.42, 3.0), 0.9, 0.18),
                      (burst(0.4, "high", 4500, 0.35), 0.35, 0.18)), 0.25, 1.4, 0.45)


def fx_alert():
    a = env(osc(note(87), 0.11, "square"), 0.002, 0.14)
    b = env(osc(note(93), 0.3, "square"), 0.002, 0.28)
    tone = filt(mix((a, 0.5), (b, 0.55, 0.08)), "low", 4200)
    return stereo(mix((tone, 1), (stab((63, 69), 0.3), 0.45, 0.08), (burst(0.02, "high", 3000, 0.015), 0.4)), 0.2)


def fx_caught():
    return stereo(mix((stab((51, 57, 58, 63), 0.35), 0.9), (stab((50, 56, 57, 62), 0.9, (4000, 300)), 1.0, 0.26),
                      (thump(130, 32, 0.7, 0.6, 3.0), 0.8, 0.26),
                      (burst(0.6, "low", (3000, 200), 0.5), 0.4, 0.26)), 0.3, 1.6, 0.6)


def fx_footstep(v):
    return stereo(mix((burst(0.09, "low", 700 + v * 140, 0.06, 0.003), 1.0),
                      (thump(105 - v * 9, 55, 0.08, 0.06, 1.5), 0.7),
                      (burst(0.03, "band", 2600 + v * 300, 0.02), 0.18, 0.012 + v * 0.004)), 0.08, tail=0.08)


def fx_sleep():
    parts = [(env(mix((osc(note(m), 0.7, vibrato=0.01), 1), (osc(note(m) * 2, 0.7), 0.15)), 0.04, 0.7), 0.5, i * 0.22)
             for i, m in enumerate((79, 76, 72, 67))]
    parts.append((whoosh(0.9, [(0, 900), (1, 200)], 0.3, 1.2), 0.35, 0.3))
    return stereo(mix(*parts), 0.45, 1.8, 0.6)


def fx_victory():
    parts = [(stab((m, m - 12), 0.14, (6000, 2000)), 0.8, t) for m, t in ((74, 0), (74, 0.13), (74, 0.26))]
    parts += [(stab((62, 69, 74, 78), 0.45), 0.9, 0.4), (stab((60, 67, 72, 76), 0.3), 0.9, 0.82),
              (stab((62, 69, 74, 78, 81), 1.2, (6000, 1500), 2.0), 1.0, 1.1),
              (thump(120, 45, 0.6, 0.5), 0.7, 1.1), (burst(0.9, "high", 5000, 0.8), 0.25, 1.1)]
    return stereo(mix(*parts), 0.3, 1.5, 0.6)


def fx_defeat():
    parts = [(stab((m, m - 12, m + 3), 0.55, (2200, 300), 1.0), 0.8, i * 0.42) for i, m in enumerate((62, 60, 57))]
    parts.append((stab((38, 50, 56), 1.4, (1500, 120), 1.5), 0.9, 1.26))
    parts.append((thump(90, 30, 1.0, 0.9), 0.7, 1.26))
    return stereo(mix(*parts), 0.4, 1.8, 0.7)


# name -> (builder, variants, peak in dBFS)
EFFECTS = {
    "ui_move": (fx_ui_move, 1, -9), "ui_select": (fx_ui_select, 1, -4), "ui_back": (fx_ui_back, 1, -7),
    "dialogue_tick": (fx_dialogue_tick, 1, -16), "dialogue_next": (fx_dialogue_next, 1, -9), "dialogue_speaker": (fx_dialogue_speaker, 1, -6),
    "swing": (fx_swing, 3, -5), "hit_light": (fx_hit_light, 3, -2.5), "hit_heavy": (fx_hit_heavy, 2, -1.5),
    "crit": (fx_crit, 1, -1), "break": (fx_break, 1, -1), "parry": (fx_parry, 1, -2), "dodge": (fx_dodge, 1, -5),
    "perfect": (fx_perfect, 1, -4), "hurt": (fx_hurt, 1, -2), "spell": (fx_spell, 1, -3), "snuff": (fx_snuff, 1, -3),
    "heal": (fx_heal, 1, -4), "eclipse": (fx_eclipse, 1, -1), "ambush": (fx_ambush, 1, -1.5),
    "alert": (fx_alert, 1, -3), "caught": (fx_caught, 1, -2), "footstep": (fx_footstep, 3, -10),
    "chain": (fx_chain, 1, -6), "iron": (fx_iron, 1, -2),
    **{"swoosh%d" % n: (functools.partial(fx_swoosh, n), 1, -11 + n) for n in range(1, 6)},
    "sleep": (fx_sleep, 1, -5), "victory": (fx_victory, 1, -3), "defeat": (fx_defeat, 1, -4),
}


# ---------------------------------------------------------------- output
def db(x):
    return 20 * math.log10(max(x, 1e-9))


def save(name, left, right, peak_db=None):
    """peak_db None: a finished music loop, written as it is."""
    g = 1.0
    if peak_db is not None:
        for channel in (left, right):
            mean = sum(channel) / len(channel)
            for i in range(len(channel)):
                channel[i] -= mean
        g = 10 ** (peak_db / 20) / max(max(map(abs, left)), max(map(abs, right)))
    if peak_db is not None:
        fade = min(length(0.012), len(left))
        for channel in (left, right):
            for i in range(fade):
                channel[-1 - i] *= i / fade
    data = array.array("h", [0]) * (2 * len(left))
    for i in range(len(left)):
        data[2 * i] = int(left[i] * g * 32767)
        data[2 * i + 1] = int(right[i] * g * 32767)
    if sys.byteorder == "big":
        data.byteswap()
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as f:
        f.setnchannels(2)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(data.tobytes())
    values = [abs(v) / 32767 for v in data]
    print("%-14s %6.2fs peak %6.1f dBFS  rms %6.1f dBFS  clipped %d" % (
        name, len(left) / RATE, db(max(values)), db(math.sqrt(sum(v * v for v in values) / len(values))),
        sum(v >= 0.999 for v in values)))


def main():
    os.makedirs(OUT, exist_ok=True)
    wanted = sys.argv[1:]
    for name, (builder, variants, peak) in EFFECTS.items():
        if wanted and name not in wanted:
            continue
        for v in range(variants):
            rng.seed("%s%d" % (name, v))
            left, right = builder(v) if variants > 1 else builder()
            save("%s_%d" % (name, v + 1), left, right, peak)
    for name, builder in gen_music.MUSIC.items():
        if wanted and name not in wanted:
            continue
        left, right = builder()
        save("music_" + name, left, right)


if __name__ == "__main__":
    main()
