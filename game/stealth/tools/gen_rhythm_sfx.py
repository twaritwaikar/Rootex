"""The sounds of the rhythm keys: A (kick), S (snare), D (cymbals), tuned to each combat track.

D is settled: the "Blade zing". A and S have five takes each, very different from one another: something
thick bursting or being cut through, wet, with a boom under it, all sounding one note of the track, baked
into one file. Their splatter comes from CC0 recordings under game/assets/downloads (RECORDINGS; credits in
audio/CREDITS.md); the boom, the pitched bodies and the droplets are synthesised. Standard library only,
plus ffmpeg.

    python game/stealth/tools/gen_rhythm_sfx.py
        writes the takes and a picker page to game/assets/sfx_candidates/ (rhythm_keys.html; not in git),
        and reports each take's dominant pitch and its loudness over the music
    python game/stealth/tools/gen_rhythm_sfx.py --install "battle=2,3 boss=1,4 boss_final=5,-"
        writes game/stealth/audio/key_<track>_<key>.wav, which the game plays on a hit note: the picked
        takes (A,S per track; "-" or a track left out keeps what is there) and the settled D of every
        track. With no picks ("") only D. Then run build_level.py, which gives the levels their voices.
"""
import array
import base64
import functools
import io
import json
import math
import os
import random
import re
import subprocess
import sys
import wave

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
OUT = os.path.join(ROOT, "game/assets/sfx_candidates")
AUDIO = os.path.join(ROOT, "game/stealth/audio")
DOWNLOADS = os.path.join(ROOT, "game/assets/downloads")
BEATMAPS = os.path.join(ROOT, "game/stealth/battle/beatmaps.lua")
SR = 44100
SNIPPET = 12.0  # seconds
TAU = 2 * math.pi

# The key of each combat track, measured from its audio (energy per semitone against the major and minor
# key profiles): kick = root of the track, snare = a note of its chord in the middle, cym = high.
# battle.wav sits between D minor (bass) and A minor (melody): A and E belong to both.
TRACKS = {
    "battle": {"title": "Fights", "key": "D minor, A in the melody", "kick": 33, "snare": 57, "cym": 81},
    "boss": {"title": "Bosses", "key": "D minor", "kick": 38, "snare": 57, "cym": 86},
    "boss_final": {"title": "Last boss", "key": "C minor", "kick": 36, "snare": 55, "cym": 84},
}
# key letter, the game's name of the key (rules.lua), the drum's band in beatmaps.lua
KEYS = (("A", "left", 1, "Kick / low"), ("S", "down", 2, "Snare / mid"), ("D", "right", 3, "Cymbals / high"))
NOTE_NAMES = "C C# D D# E F F# G G# A A# B".split()


def hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def note_name(midi):
    return "%s%d" % (NOTE_NAMES[midi % 12], midi // 12 - 1)


def target(track, key):
    return TRACKS[track][{"A": "kick", "S": "snare", "D": "cym"}[key]]


# Building blocks ------------------------------------------------------------

_KENNEY = "oga-50-rpg-sound-effects/x_RPGsounds_Kenney/OGG/"
_DUCK = "oga-80-cc0-rpg-sfx/x_80-CC0-RPG-SFX_0/"
_DUCK100 = "oga-100-cc0-sfx/x_100-CC0-SFX_0/"
_SLIME = "oga-rpg-sound-pack/x_rpg_sound_pack/RPG Sound Pack/NPC/"
_SCIFI = "oga-sci-fi-sounds/x_sci-fi_sounds/Audio/"
_SQUISH = "squish_oga/"
# All CC0 (downloads/sources.json)
RECORDINGS = {
    "squish1": _SQUISH + "squish_01_0.mp3", "squish2": _SQUISH + "squish_02.mp3",
    "squish3": _SQUISH + "squish_03.mp3", "squish4": _SQUISH + "squish_04.mp3",
    "squish5": _SQUISH + "squish_05.mp3", "squish6": _SQUISH + "squish_06.mp3",
    "pop": _SQUISH + "squishpop.mp3", "squishsplat": _SQUISH + "squishsplat_impact.mp3",
    "knife": _KENNEY + "knifeSlice.ogg", "knife2": _KENNEY + "knifeSlice2.ogg", "chop": _KENNEY + "chop.ogg",
    "blade1": _DUCK + "blade_01.ogg",
    "gore1": _DUCK + "creature_slime_01.ogg", "gore2": _DUCK + "creature_slime_02.ogg",
    "slime6": _SLIME + "slime/slime6.wav", "slime8": _SLIME + "slime/slime8.wav",
    "slime9": _SLIME + "slime/slime9.wav", "slime10": _SLIME + "slime/slime10.wav",
    "bite": _SLIME + "beetle/bite-small3.wav", "bite2": _SLIME + "beetle/bite-small.wav",
    "splash1": _DUCK100 + "splash_01.ogg", "splash2": _DUCK100 + "splash_02.ogg", "plop": _DUCK100 + "plop_02.ogg",
    "ooze": _SCIFI + "slime_000.ogg", "crunch": _SCIFI + "explosionCrunch_000.ogg",
    "blast": _SCIFI + "lowFrequency_explosion_001.ogg",
}


@functools.lru_cache(maxsize=None)
def recording(name):
    """A recording from its first sound on, mono, peak 1."""
    path = os.path.join(DOWNLOADS, RECORDINGS[name])
    if not os.path.exists(path):
        sys.exit("missing " + path)
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", str(SR), "-f", "s16le", "-"],
                         capture_output=True, check=True).stdout
    x = array.array("h", raw)
    top = max(map(abs, x))
    start = next(i for i, v in enumerate(x) if abs(v) > top * 0.08)
    return tuple(v / top for v in x[start:])


def clip(name, seconds, speed=1.0, fade=0.04):
    """The first `seconds` of a recording played at `speed`, faded out."""
    x = recording(name)
    n = min(int(seconds * SR), int((len(x) - 1) / speed))
    out = []
    for i in range(n):
        p = i * speed
        j = int(p)
        out.append((x[j] + (x[j + 1] - x[j]) * (p - j)) * min(1.0, (n - i) / (fade * SR)))
    return out


def silence(seconds):
    return [0.0] * int(seconds * SR)


def mix(out, part, gain=1.0, at=0.0):
    start = int(at * SR)
    for i in range(min(len(part), len(out) - start)):
        out[start + i] += part[i] * gain


def level(x, peak=1.0):
    top = max(map(abs, x)) or 1.0
    return [v * peak / top for v in x]


def osc(seconds, freq, decay, attack=0.001, shape=math.sin, phase=0.0):
    """freq: Hz, or a function of the time."""
    out = []
    for i in range(int(seconds * SR)):
        t = i / SR
        f = freq(t) if callable(freq) else freq
        phase += f / SR
        out.append(shape(TAU * phase) * math.exp(-t / decay) * min(1.0, t / attack))
    return out


def noise(seconds, decay, seed, attack=0.0005):
    rng = random.Random(seed)
    return [(rng.random() * 2 - 1) * math.exp(-i / SR / decay) * min(1.0, i / SR / attack)
            for i in range(int(seconds * SR))]


def biquad(x, kind, freq, q=0.707):
    w = TAU * min(freq, SR * 0.45) / SR
    alpha, c = math.sin(w) / (2 * q), math.cos(w)
    if kind == "low":
        b = ((1 - c) / 2, 1 - c, (1 - c) / 2)
    elif kind == "high":
        b = ((1 + c) / 2, -(1 + c), (1 + c) / 2)
    else:  # band
        b = (alpha, 0.0, -alpha)
    a0, a1, a2 = 1 + alpha, -2 * c, 1 - alpha
    b0, b1, b2 = (v / a0 for v in b)
    a1, a2 = a1 / a0, a2 / a0
    out, x1, x2, y1, y2 = [], 0.0, 0.0, 0.0, 0.0
    for v in x:
        y = b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x1, x2, y1, y2 = v, x1, y, y1
        out.append(y)
    return out


def drive(x, amount):
    top = math.tanh(amount)
    return [math.tanh(v * amount) / top for v in x]


def drop(f, times, seconds):
    """A pitch which falls onto f from `times` above it."""
    return lambda t: f * (1 + (times - 1) * math.exp(-t / seconds))


def droplets(seconds, note, seed, count):
    """The spatter: short rising blips on the chord of the note, thinning out."""
    rng, out = random.Random(seed), silence(seconds)
    for _ in range(count):
        at = 0.02 + rng.random() ** 1.6 * (seconds - 0.07)
        f = hz(note + rng.choice((0, 7, 12, 19, 24)))
        mix(out, osc(0.03, drop(f, 0.7, 0.006), 0.008), rng.uniform(0.3, 1.0) * (1 - at / seconds), at)
    return out


def sing(x, note, q=30.0):
    """A recording made to ring the note: what of it passes narrow resonators on the note and its octave."""
    out = [0.0] * len(x)
    for k, gain in ((0, 1.0), (12, 0.6)):
        mix(out, biquad(biquad(x, "band", hz(note + k), q), "band", hz(note + k), q * 0.4), gain)
    return level(out)


def splat(seconds, parts, low=90, high=9000):
    """Recordings laid over each other: (name, delay, speed, gain)."""
    out = silence(seconds)
    for name, at, speed, gain in parts:
        mix(out, level(clip(name, seconds - at, speed, 0.07)), gain, at)
    return level(biquad(biquad(out, "high", low), "low", high))


def boom(seconds, note, decay, falls=3.0, settle=0.014):
    """A tuned low drop with its octaves, so that the note is heard on small speakers too."""
    out = osc(seconds, drop(hz(note), falls, settle), decay, attack=0.002)
    mix(out, osc(seconds, drop(hz(note + 12), falls * 0.7, settle), decay * 0.8, attack=0.002), 0.5)
    mix(out, osc(seconds, hz(note + 24), decay * 0.5, attack=0.004), 0.18)
    return level(out)


def groan(seconds, note, seed, rate=27.0):
    """Something wet tearing open: noise through a mouth which opens and shuts, over a trembling tone."""
    rng, f = random.Random(seed), hz(note)
    out, y1, y2, phase = [], 0.0, 0.0, 0.0
    for i in range(int(seconds * SR)):
        t = i / SR
        mouth = f * 2 * (1 + 2.2 * math.sin(math.pi * min(1.0, t / (seconds * 0.8))))
        r = 0.985
        y = (rng.random() * 2 - 1) + 2 * r * math.cos(TAU * mouth / SR) * y1 - r * r * y2
        y1, y2 = y, y1
        tremble = 0.55 + 0.45 * math.sin(TAU * rate * t + 2 * math.sin(TAU * 11 * t))
        phase += f / SR
        voice = math.tanh(3 * math.sin(TAU * phase))
        env = min(1.0, t / 0.006) * math.exp(-max(0.0, t - 0.08) / (seconds * 0.25))
        out.append((y * 0.035 + voice * 0.75) * tremble * env)
    return level(out)


# The takes ------------------------------------------------------------------

# Per key: length (short enough for a run of notes), how fast the recordings play, how far above the boom's
# octave the splat sings, how long the boom rings and how heavy it is
SHAPES = {
    "A": {"length": 0.38, "speed": 0.85, "lift": 0, "boom": 1.0, "weight": 1.0},
    "S": {"length": 0.30, "speed": 1.15, "lift": 0, "boom": 0.6, "weight": 0.6},
}


def squash(out, key, note, shape):
    """A fruit squashed flat: the splat of the impact, pulp after it, a round boom."""
    n, s = shape["length"], shape["speed"]
    wet = splat(n, (("squishsplat", 0.0, s * 0.85, 1.0), ("squish6", 0.035, s * 0.75, 0.9),
                    ("splash1", 0.02, s, 0.45)))
    mix(out, wet, 1.0)
    mix(out, sing(wet, note + 12 if key == "S" else note + 24), 0.25)
    mix(out, boom(n, note, 0.11 * shape["boom"], 2.6), 1.0 * shape["weight"])
    if key == "S":  # the small boom needs help to carry the note
        mix(out, osc(n, hz(note), 0.11, attack=0.004), 0.8)


def gut(out, key, note, shape):
    """A gut wrenched open: two slow, deep squelches around a catch, the note groaning under them."""
    n, s = shape["length"], shape["speed"]
    body = note if key == "S" else note + 12
    wet = splat(n, (("squish4", 0.0, s * 0.62, 1.0), ("squish2", 0.13, s * 0.6, 1.0), ("ooze", 0.0, s * 1.4, 0.35),
                    ("gore1", 0.1, s * 0.65, 0.5)), high=6500)
    mix(out, wet, 1.0)
    mix(out, groan(n, body, 62), 0.45)
    mix(out, sing(wet, body), 0.3)
    if key == "S":
        mix(out, osc(n, hz(note), 0.12, attack=0.004), 0.6, 0.014)
    mix(out, boom(n, note, 0.09 * shape["boom"], 2.0, 0.01), 0.95 * shape["weight"], 0.02)


def pop(out, key, note, shape):
    """Skin bursting: a sharp pop and crack, a spray, a short tight boom. The snappiest."""
    n, s = shape["length"], shape["speed"]
    mix(out, splat(0.1, (("pop", 0.0, s, 1.0), ("chop", 0.0, s, 0.55), ("bite2", 0.012, s, 0.45)), low=200,
                   high=12000), 1.0)
    spray = splat(n, (("squish3", 0.03, s * 1.15, 1.0), ("squish5", 0.08, s, 0.8), ("pop", 0.075, s * 0.75, 0.9)))
    mix(out, spray, 0.9)
    mix(out, sing(spray, note + 12 if key == "S" else note + 24, 45), 0.22)
    mix(out, boom(n, note, 0.065 * shape["boom"], 5.0, 0.007), 0.95 * shape["weight"], 0.012)
    if key == "S":
        mix(out, osc(n, hz(note), 0.09, attack=0.004), 0.85, 0.014)


def cleaver(out, key, note, shape):
    """Two blows in one: the hiss of a heavy blade, a breath, and the whole thing splitting open."""
    n, s = shape["length"], shape["speed"]
    gap = 0.045 if key == "A" else 0.032
    mix(out, biquad(level(clip("knife", gap + 0.04, s * 1.3, 0.02)), "high", 1500), 0.6)
    mix(out, biquad(noise(gap, 1.0, 64, attack=gap * 0.9), "high", 4000), 0.25)
    wet = splat(n - gap, (("squishsplat", 0.0, s * 0.7, 1.0), ("squish1", 0.015, s * 0.8, 0.9),
                          ("squish4", 0.07, s * 0.9, 0.6), ("blast", 0.0, s, 0.35)), low=60)
    mix(out, wet, 1.0, gap)
    mix(out, sing(wet, note + 12 if key == "S" else note + 24), 0.22, gap)
    mix(out, boom(n - gap, note, 0.13 * shape["boom"], 3.0, 0.008), 1.1 * shape["weight"], gap)
    if key == "S":
        mix(out, osc(n - gap, hz(note), 0.09, attack=0.004), 0.7, gap)


def slap(out, key, note, shape):
    """Wet flesh slapped down three times, over a pitch which bends up into the note."""
    n, s = shape["length"], shape["speed"]
    body = note + 12 if key == "A" else note
    bend = lambda t: hz(body) * (1 - 0.55 * math.exp(-t / 0.022)) * (1 + 0.035 * math.sin(TAU * 19 * t) * min(1, t / 0.1))
    jelly = osc(n, bend, n * 0.3, attack=0.003)
    mix(jelly, osc(n, lambda t: bend(t) * 2.0, n * 0.15), 0.4)
    mix(out, drive(jelly, 1.8), 0.6)
    wet = splat(n, (("squish5", 0.0, s * 0.9, 1.0), ("squish1", 0.09, s * 1.1, 0.95), ("squish3", 0.18, s * 1.25, 0.8),
                    ("squishsplat", 0.0, s, 0.7)), high=7000)
    mix(out, wet, 1.0)
    mix(out, boom(n, note, 0.075 * shape["boom"], 1.8), 0.65 * shape["weight"])


TAKES = (("Squash hit", squash), ("Gut wrench", gut), ("Pop burst", pop), ("Cleaver", cleaver),
         ("Triple slap", slap))


def zing(note):
    """The settled D, "Blade zing", exactly as picked."""
    f, out = hz(note), silence(0.45)
    mix(out, biquad(noise(0.22, 0.06, 35, attack=0.004), "band", 6000, 1.4), 1.6)
    mix(out, osc(0.3, drop(f * 2, 0.8, 0.03), 0.09), 0.45)
    mix(out, osc(0.3, drop(f * 3, 0.8, 0.03), 0.07), 0.3)
    return drive(out, 1.5)


# The shape of each take in time (seconds), laid over it after the saturation, which would otherwise press all
# five into the same block
def _fall(t, tau):
    return math.exp(-max(0.0, t) / tau)


ENVELOPES = {
    "Squash hit": lambda t: _fall(t - 0.06, 0.1),
    # two heaves: the tear, a catch, then it gives way
    "Gut wrench": lambda t: (0.5 + 0.5 * min(1.0, t / 0.05)) * (1 - 0.8 * math.exp(-((t - 0.12) / 0.022) ** 2))
    * _fall(t - 0.23, 0.07),
    # the pop, then what flies out of it
    "Pop burst": lambda t: max(_fall(t, 0.022), 0.8 * _fall(t - 0.075, 0.06) * (t > 0.075),
                               0.6 * _fall(t - 0.034, 0.02) * (t > 0.034)),
    # the blade, a hole, the blow
    "Cleaver": lambda t: 0.55 * min(1.0, t / 0.02) if t < 0.052 else (0.06 if t < 0.072 else _fall(t - 0.1, 0.1)),
    # three slaps, each weaker
    "Triple slap": lambda t: (1.0 if t < 0.075 else 0.85 if t < 0.165 else 0.7) * _fall(t - 0.02, 0.2)
    * (1 - 0.75 * math.exp(-((t - 0.078) / 0.014) ** 2)) * (1 - 0.75 * math.exp(-((t - 0.168) / 0.014) ** 2)),
}


# A and S are brought to this loudness (RMS of the first 150 ms) under this peak, which leaves room for the
# music: key volume x peak + music volume stays below full scale
LOUDNESS = {"A": 0.21, "S": 0.18}
PEAK = 0.64
SETTLED = 5  # the number the zing had among the takes of D


def take(track, key, n=SETTLED):
    """(name of the take, its samples)."""
    note = target(track, key)
    if key == "D":
        x = zing(note)
        head = x[:int(0.15 * SR)]
        rms_ = math.sqrt(sum(v * v for v in head) / len(head))
        gain = min(0.14 / rms_, 0.92 / max(abs(v) for v in x))
        fade = int(0.03 * SR)
        return "Blade zing", [v * gain * min(1.0, (len(x) - i) / fade) for i, v in enumerate(x)]
    name, make = TAKES[n - 1]
    shape = SHAPES[key]
    out = silence(shape["length"])
    make(out, key, note, shape)
    x = level(biquad(out, "high", 28))
    head = int(0.15 * SR)

    stretch = 1.0 if key == "A" else 1.25  # S runs through its shape sooner
    shaped = [ENVELOPES[name](i / SR * stretch) for i in range(len(x))]

    def pressed(amount):
        # packed thick by soft clipping until it has its loudness
        return [PEAK * v * e for v, e in zip(drive(x, amount), shaped)]

    low, high = 0.05, 30.0
    for _ in range(14):
        mid = math.sqrt(low * high)
        if rms(pressed(mid)[:head]) < LOUDNESS[key]:
            low = mid
        else:
            high = mid
    fade = int(0.035 * SR)
    return name, [v * min(1.0, (len(x) - i) / fade) for i, v in enumerate(pressed(low))]


def wav_bytes(x):
    f = io.BytesIO()
    with wave.open(f, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(b"".join(int(max(-1.0, min(1.0, v)) * 32767).to_bytes(2, "little", signed=True) for v in x))
    return f.getvalue()


def save(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)


# Checks ---------------------------------------------------------------------

def dominant(x):
    """The strongest frequency (Hz) of a take after the flash of the strike, to 5 cents."""
    part = x[int(0.035 * SR):int(0.25 * SR)]
    part = [sum(part[i:i + 4]) / 4 for i in range(0, len(part) - 3, 4)]
    n, rate = len(part), SR / 4
    part = [v * (0.5 - 0.5 * math.cos(TAU * i / n)) for i, v in enumerate(part)]

    def power(f):
        c, s1, s2 = 2 * math.cos(TAU * f / rate), 0.0, 0.0
        for v in part:
            s1, s2 = v + c * s1 - s2, s1
        return s1 * s1 + s2 * s2 - c * s1 * s2

    coarse = max((40 * 2 ** (i / 48) for i in range(int(48 * math.log2(4000 / 40)))), key=power)
    return max((coarse * 2 ** (c / 1200) for c in range(-25, 30, 5)), key=power)


def pitch_report(x, midi):
    f = dominant(x)
    semitones = 69 + 12 * math.log2(f / 440)
    cents = ((semitones - midi + 6) % 12 - 6) * 100  # any octave
    return f, note_name(int(round(semitones))), cents


def rms(x):
    return math.sqrt(sum(v * v for v in x) / len(x))


# as battle/sfx.lua plays them
MUSIC_VOLUME, KEY_VOLUME = 0.45, 0.85


def against_music(music, hits, takes):
    """(dB of the strokes over the music under them, median; the highest peak of the two together)."""
    with wave.open(io.BytesIO(music), "rb") as w:
        low = array.array("h", w.readframes(w.getnframes()))
    song = [low[min(i // 2, len(low) - 1)] / 32768 * MUSIC_VOLUME for i in range(len(low) * 2)]
    over, bus = [], list(song)
    for at, band in hits:
        x = takes["ASD"[band - 1]]
        start = int(at * SR)
        under = song[start:start + int(0.15 * SR)]
        over.append(20 * math.log10(rms(x[:len(under)]) * KEY_VOLUME / max(rms(under), 1e-4)))
        mix(bus, x, KEY_VOLUME, at)
    return sorted(over)[len(over) // 2], max(map(abs, bus))


# The picker -----------------------------------------------------------------

def beatmap(track):
    """(downbeat times, [(time, band)]) of a track, from beatmaps.lua."""
    with open(BEATMAPS, encoding="utf-8") as f:
        text = f.read()
    block = text[text.index('["game/assets/music/%s.wav"]' % track):]
    numbers = lambda name: [float(v) for v in
                            re.search(r"\b%s = \{(.*?)\}" % name, block, re.S).group(1).split(",") if v.strip()]
    downbeat = int(re.search(r"downbeat = (\d+)", block).group(1))
    return numbers("beats")[downbeat - 1::4], list(zip(numbers("hits"), (int(b) for b in numbers("bands"))))


def snippet(track):
    """The stretch of the track, from a downbeat, in which the rarest drum is heard the most; and its hits."""
    bars, hits = beatmap(track)

    def inside(start):
        return [(t - start, b) for t, b in hits if start <= t < start + SNIPPET - 0.3]

    def score(start):
        counts = [sum(1 for _, b in inside(start) if b == band) for band in (1, 2, 3)]
        return (min(counts), sum(counts))

    start = max(bars[:-8], key=score)
    source = os.path.join(ROOT, "game/assets/music/%s.wav" % track)
    data = subprocess.run(["ffmpeg", "-v", "error", "-ss", "%.3f" % start, "-t", str(SNIPPET), "-i", source,
                           "-ac", "1", "-ar", "22050", "-f", "wav", "-"], capture_output=True, check=True).stdout
    return start, data, inside(start)


def uri(data):
    return "data:audio/wav;base64," + base64.b64encode(data).decode("ascii")


def picker():
    data = []
    print("%-11s %-18s %9s %5s %7s %6s" % ("track", "take", "dominant", "note", "target", "cents"))
    for track, info in TRACKS.items():
        start, music, hits = snippet(track)
        entry = {"id": track, "title": "%s: %s.wav" % (info["title"], track), "key": info["key"],
                 "start": round(start, 1), "music": uri(music),
                 "hits": [[round(t, 3), b] for t, b in hits], "keys": []}
        made = {}
        for key, _, band, drum in KEYS:
            takes = []
            for n in (SETTLED,) if key == "D" else range(1, 6):
                name, x = take(track, key, n)
                made[(key, n)] = x
                f, note, cents = pitch_report(x, target(track, key))
                print("%-11s %s%d %-15s %7.1f Hz %5s %7s %+6.0f" % (
                    track, key, n, name, f, note, note_name(target(track, key)), cents))
                wav = wav_bytes(x)
                save(os.path.join(OUT, "rhythm_keys", track, "%s_%d.wav" % (key, n)), wav)
                takes.append({"n": n, "name": name, "data": uri(wav)})
            entry["keys"].append({"key": key, "band": band, "drum": drum, "settled": key == "D",
                                  "note": note_name(target(track, key)), "takes": takes})
        data.append(entry)
        for n in range(1, 6):
            takes = {"A": made[("A", n)], "S": made[("S", n)], "D": made[("D", SETTLED)]}
            over, peak = against_music(music, hits, takes)
            print("%s, takes #%d with the zing on the snippet (%.0f s, %d hits): %+.1f dB over the music, "
                  "peak of the mix %.2f" % (track, n, start, len(hits), over, peak))
    page = PAGE.replace("/*DATA*/", json.dumps(data))
    save(os.path.join(OUT, "rhythm_keys.html"), page.encode("utf-8"))
    print(os.path.join(OUT, "rhythm_keys.html"))


PAGE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Sound picker: rhythm keys, round 3</title>
<style>
:root{--bg:#121114;--card:#1c1b20;--line:#34323b;--text:#e6e2da;--dim:#9a958c;--amber:#ffb02e}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:15px/1.45 system-ui,sans-serif}
main{max-width:900px;margin:0 auto;padding:16px 16px 140px}h1{font-size:22px}h2{color:var(--amber);border-bottom:1px solid var(--line);margin-top:36px}
.ev{background:var(--card);border:1px solid var(--line);border-radius:6px;padding:12px;margin:12px 0}.ev.done{border-color:var(--amber)}
.ev h3{margin:0;font-size:16px}.when{color:var(--dim);font-size:13px}
.row{display:flex;gap:10px;align-items:center;flex-wrap:wrap;border-top:1px solid var(--line);padding:6px 0}
.row label{min-width:170px;cursor:pointer}
button{background:#2a2830;color:var(--text);border:1px solid var(--line);border-radius:4px;padding:5px 10px;cursor:pointer}
footer{position:fixed;left:0;right:0;bottom:0;background:#0d0c0fee;border-top:1px solid var(--line);padding:10px 16px;display:flex;gap:14px;align-items:center;flex-wrap:wrap}
footer .go{background:var(--amber);color:#121114;border:0;font-weight:700}
#out{display:none;width:100%;height:70px;background:#0d0c0f;color:var(--text)}
</style></head><body><main>
<h1>Pick the key sounds, round 3</h1>
<p>D is settled (your Blade zing) and already in the game. Pick A (kick) and S (snare) for each track: five new
takes built on recorded squishes, each one baked stroke with a boom, tuned to the track. <b>&#9654; on the track</b> plays 12 s of the
music with it on every hit of its drum, with your other picks and the zing; <b>&#9654; fast run</b> plays five in quick
succession. You can also press A, S, D yourself. Choices are saved in this browser; end with <b>Copy my picks</b>.</p>
<div id="list"></div></main>
<footer><button class="go" id="copy">Copy my picks</button><button id="stop">Stop</button>
<label>Music <input type="range" id="music" min="0" max="1" step="0.05" value="0.45"></label>
<label>Keys <input type="range" id="keys" min="0" max="1" step="0.05" value="0.85"></label>
<span id="count"></span><textarea id="out" readonly></textarea></footer>
<script>
const DATA=/*DATA*/, KEY="stealth-rhythm-key-picks-3";
let st={};try{st=JSON.parse(localStorage.getItem(KEY))||{}}catch(e){}
const el=(t,p={},...c)=>{const n=Object.assign(document.createElement(t),p);n.append(...c);return n};
let ctx=null,musicGain,keyGain,playing=[],current=DATA[0];
const buffers={};
function audio(){if(!ctx){ctx=new AudioContext();musicGain=ctx.createGain();keyGain=ctx.createGain();
  musicGain.connect(ctx.destination);keyGain.connect(ctx.destination);volumes()}ctx.resume();return ctx}
function volumes(){if(ctx){musicGain.gain.value=+music.value;keyGain.gain.value=+keys.value}}
function load(uri){return buffers[uri]||(buffers[uri]=audio().decodeAudioData(
  Uint8Array.from(atob(uri.split(",")[1]),c=>c.charCodeAt(0)).buffer))}
async function play(uri,gain,when){const b=await load(uri),s=ctx.createBufferSource();s.buffer=b;s.connect(gain);
  s.start(when);playing.push(s)}
function stopAll(){for(const s of playing)try{s.stop()}catch(e){}playing=[]}
const picked=(track,key)=>key.settled?key.takes[0].n:st[track.id+" "+key.key];
const sound=(key,n)=>key.takes.find(t=>t.n===n).data;
async function onTrack(track,key,n){stopAll();current=track;audio();
  const sounds=track.keys.map(k=>{const pick=k===key?n:picked(track,k);return pick?sound(k,pick):null});
  await Promise.all([track.music,...sounds.filter(Boolean)].map(load));stopAll();
  const t=ctx.currentTime+0.1;play(track.music,musicGain,t);
  for(const [at,band] of track.hits){const i=track.keys.findIndex(k=>k.band===band);if(sounds[i])play(sounds[i],keyGain,t+at)}}
async function run(track,data){stopAll();current=track;audio();await load(data);const t=ctx.currentTime+0.05;
  for(let i=0;i<5;i++)play(data,keyGain,t+i*0.3)}
function refresh(){let done=0,all=0;for(const t of DATA)for(const k of t.keys){if(k.settled)continue;all++;const p=picked(t,k);if(p)done++;
  const box=document.getElementById(t.id+k.key);box.classList.toggle("done",!!p);
  for(const i of box.querySelectorAll("input"))i.checked=+i.value===p}
  count.textContent=done+" of "+all+" picked"}
function save(){try{localStorage.setItem(KEY,JSON.stringify(st))}catch(e){}refresh()}
for(const track of DATA){
  list.append(el("h2",{},track.title),el("div",{className:"when"},"Key: "+track.key+". Snippet from "+track.start+" s."),
    el("button",{onclick:()=>onTrack(track)},"\\u25B6 the track with my picks"));
  for(const key of track.keys){
    const box=el("section",{className:"ev"+(key.settled?" done":""),id:track.id+key.key},
      el("h3",{},key.key+"  "+key.drum+"  (tuned to "+key.note+")"+(key.settled?"  - settled":"")));
    for(const take of key.takes){
      const row=el("div",{className:"row"});
      if(key.settled)row.append(el("label",{},take.name));
      else{const radio=el("input",{type:"radio",name:track.id+key.key,value:take.n});
        radio.onchange=()=>{st[track.id+" "+key.key]=take.n;save()};
        row.append(el("label",{},radio," #"+take.n+" "+take.name))}
      row.append(el("button",{onclick:()=>{current=track;audio();play(take.data,keyGain,0)}},"\\u25B6 alone"),
        el("button",{onclick:()=>onTrack(track,key,take.n)},"\\u25B6 on the track"),
        el("button",{onclick:()=>run(track,take.data)},"\\u25B6 fast run"));
      if(!key.settled)row.append(el("button",{onclick:()=>{for(const t of DATA)st[t.id+" "+key.key]=take.n;save()}},"use #"+take.n+" for every track"));
      box.append(row)}
    list.append(box)}
}
document.addEventListener("keydown",e=>{const k=current.keys.find(k=>k.key===e.key.toUpperCase());
  if(k&&!e.repeat&&!e.ctrlKey&&!e.metaKey&&picked(current,k)){audio();play(sound(k,picked(current,k)),keyGain,0)}});
music.oninput=keys.oninput=volumes;stop.onclick=stopAll;
copy.onclick=async()=>{const t="Rhythm key picks (A,S): "+DATA.map(tr=>tr.id+"="+tr.keys.filter(k=>!k.settled).map(k=>picked(tr,k)||"-").join(",")).join(" ");
  out.value=t;out.style.display="block";out.select();
  let ok=false;try{await navigator.clipboard.writeText(t);ok=true}catch(e){try{ok=document.execCommand("copy")}catch(_){}}
  copy.textContent=ok?"Copied":"Select the text and copy";setTimeout(()=>copy.textContent="Copy my picks",2000)};
refresh();
</script></body></html>
"""


def install(picks):
    chosen = dict(part.split("=") for part in picks.split())
    for track in TRACKS:
        numbers = chosen.pop(track, "").split(",")
        wanted = [(key, name, int(n)) for (key, name, _, _), n in zip(KEYS, numbers) if n not in ("", "-")]
        for key, name, n in [w for w in wanted if w[0] != "D"] + [("D", "right", SETTLED)]:
            path = os.path.join(AUDIO, "key_%s_%s.wav" % (track, name))
            save(path, wav_bytes(take(track, key, n)[1]))
            print(path)
    if chosen:
        sys.exit("unknown track: " + ", ".join(chosen))
    print("Now run game/stealth/tools/build_level.py, so that the levels get the voices.")


def main():
    if len(sys.argv) > 2 and sys.argv[1] == "--install":
        install(sys.argv[2])
    else:
        picker()


if __name__ == "__main__":
    main()
