"""The sounds of the rhythm keys: W, A (kick), S (snare), D (cymbals), tuned to each combat track.

A, S and D are settled. W, the fourth string, has five takes: cuts of the same family as D at a note of its own, each
in three slight variants which the game plays in turn; one of them stands in until a take is picked. A and S are
something thick bursting with a boom under it. All sound one note of the track, baked into one file. The splatter
comes from CC0 recordings under game/assets/downloads (RECORDINGS; credits in audio/CREDITS.md); the boom, the
pitched bodies and the droplets are synthesised. Standard library only, plus ffmpeg.

    python game/stealth/tools/gen_rhythm_sfx.py
        writes the takes and a picker page to game/assets/sfx_candidates/ (rhythm_keys.html; not in git),
        and reports each take's dominant pitch and its loudness over the music
    python game/stealth/tools/gen_rhythm_sfx.py --install "battle=2 boss=4 boss_final=1"
        writes game/stealth/audio/key_<track>_<key>.wav, which the game plays on a hit note: the settled A, S and D
        and the W take picked per track (W and D with their variants, key_<track>_<key>_2.wav and _3.wav). A track
        left out gets W_INSTALLED. Each take gets a crack and a knock over it (PUNCH), and the mouse's two sounds
        and the hype's boom (IMPACTS) are written beside them. Then run build_level.py, which gives the levels their voices.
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
# key profiles): kick = root of the track, snare = a note of its chord in the middle, cym = high, top = the fifth.
# battle.wav sits between D minor (bass) and A minor (melody): A and E belong to both.
TRACKS = {
    "battle": {"title": "Fights", "key": "D minor, A in the melody", "kick": 33, "snare": 57, "cym": 81, "top": 76},
    "boss": {"title": "Bosses", "key": "D minor", "kick": 38, "snare": 57, "cym": 86, "top": 81},
    "boss_final": {"title": "Last boss", "key": "C minor", "kick": 36, "snare": 55, "cym": 84, "top": 79},
}
# key letter, the game's name of the key (rules.lua), the drum's band in beatmaps.lua
KEYS = (("A", "left", 1, "Kick / low"), ("S", "down", 2, "Snare / mid"), ("D", "right", 3, "Cymbals / high"),
        ("W", "up", 4, "The fourth string"))
NOTE_NAMES = "C C# D D# E F F# G G# A A# B".split()


def hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def note_name(midi):
    return "%s%d" % (NOTE_NAMES[midi % 12], midi // 12 - 1)


def target(track, key):
    return TRACKS[track][{"A": "kick", "S": "snare", "D": "cym", "W": "top"}[key]]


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


# The takes of D -------------------------------------------------------------

VARIANTS = 3  # of each take of D, played in turn (tools/audio_entities.py)


def soft(x, top=4200, low=350):
    """The bite taken off: 24 dB per octave above `top`."""
    return biquad(biquad(biquad(x, "low", top), "low", top), "high", low)


def pluck(seconds, note, decay, slide=1.25, settle=0.008):
    """The note of a cut: a round tone which falls onto it, with a little of its octave. No ring."""
    f = hz(note)
    out = osc(seconds, drop(f, slide, settle), decay, attack=0.004)
    mix(out, osc(seconds, drop(f * 2, slide, settle), decay * 0.5, attack=0.004), 0.12)
    return out


def wet_part(seconds, name, speed, top=4200, late=0.0):
    out = silence(seconds)
    mix(out, level(clip(name, seconds - late, speed, 0.05)), 1.0, late)
    return level(soft(out, top))


# Each take: (name, length, make(out, note, speed, delay, seed)). speed, delay and seed are what differ between
# the variants; the note does not
def soft_snip(out, note, speed, delay, seed):
    n = len(out) / SR
    mix(out, wet_part(n, "squish5", 1.5 * speed, late=delay), 0.55)
    mix(out, pluck(n, note, 0.04), 0.7)


def wet_slit(out, note, speed, delay, seed):
    """A short draw of the edge, then the flesh parting."""
    n = len(out) / SR
    draw = soft(noise(0.07, 0.03, seed, attack=0.025), 3800, 1200)
    mix(out, level(draw), 0.22)
    mix(out, wet_part(n, "squish3", 1.25 * speed, late=0.02 + delay), 0.55)
    mix(out, pluck(n - 0.02, note, 0.05, 1.5, 0.014), 0.7, 0.02)


def juicy_nick(out, note, speed, delay, seed):
    n = len(out) / SR
    mix(out, wet_part(n, "pop", 1.15 * speed, 3600), 0.5)
    mix(out, wet_part(n, "squish2", 1.6 * speed, late=0.018 + delay), 0.4)
    mix(out, pluck(n, note, 0.035, 0.8), 0.75)
    mix(out, pluck(n, note - 12, 0.03), 0.3)


def melon_sliver(out, note, speed, delay, seed):
    """Deeper: the rind, with the octave below under the note."""
    n = len(out) / SR
    mix(out, wet_part(n, "squish6", 1.3 * speed, 3200, delay), 0.6)
    mix(out, wet_part(n, "knife2", 1.0 * speed, 3000), 0.2)
    mix(out, pluck(n, note - 12, 0.05, 1.4), 0.55)
    mix(out, pluck(n, note, 0.045), 0.5)


def dew_cut(out, note, speed, delay, seed):
    """The lightest: a small squelch and two drops."""
    n = len(out) / SR
    mix(out, wet_part(n, "squish1", 1.7 * speed, 4000, delay), 0.35)
    mix(out, pluck(n, note, 0.042, 0.75, 0.006), 0.7)
    mix(out, pluck(0.08, note + 7, 0.014, 0.75), 0.2, 0.035 + delay)
    mix(out, pluck(0.07, note + 12, 0.012, 0.75), 0.08, 0.065 + delay * 2)
    mix(out, soft(droplets(n, note - 12, seed, 5), 3500), 0.09)


CUTS = (("Soft snip", 0.17, soft_snip), ("Wet slit", 0.22, wet_slit), ("Juicy nick", 0.18, juicy_nick),
        ("Melon sliver", 0.22, melon_sliver), ("Dew cut", 0.17, dew_cut))
# speed of the recordings, delay of the second sound (s), seed
VARY = ((1.0, 0.0, 11), (0.93, 0.005, 23), (1.08, 0.003, 37))
CUT_LOUDNESS, CUT_PEAK = 0.12, 0.6  # RMS of the first 150 ms; the zing had 0.14 and up to 0.92


def cut(note, n, variant):
    name, seconds, make = CUTS[n - 1]
    speed, delay, seed = VARY[variant]
    out = silence(seconds)
    make(out, note, speed, delay, seed)
    x = drive(level(out), 1.1)
    head = x[:int(0.15 * SR)]
    gain = min(CUT_LOUDNESS / rms(head), CUT_PEAK / max(map(abs, x)))
    rise, fade = int(0.004 * SR), int(0.04 * SR)
    return name, [v * gain * min(1.0, i / rise, (len(x) - i) / fade) for i, v in enumerate(x)]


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
SETTLED = {"A": 3, "S": 1}  # the takes picked: Pop burst, Squash hit
D_PICKED = {"battle": 3, "boss": 4, "boss_final": 3}
W_INSTALLED = 2  # the take of W which the game has until one is picked: Wet slit
CUT_KEYS = ("D", "W")  # made of CUTS, with variants


def take(track, key, n, variant=0):
    """(name of the take, its samples). Only D and W have variants."""
    note = target(track, key)
    if key in CUT_KEYS:
        return cut(note, n, variant)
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


# The punch ----------------------------------------------------------------

# Laid over each installed take, so that it lands at once and cuts through the music: a crack at the very
# start and a knock falling fast onto the note, the whole clipped softly and brought up to a set peak.
# crack, knock and thump are their levels against the take's own peak of 1. The cuts (D and W) get less, so
# that they stay soft and wet. sfx.lua plays the keys at 0.85 and dips the music under them, which keeps
# 0.85 * peak + music below full scale
PUNCH = {
    "A": {"crack": 0.55, "knock": 0.9, "thump": 0.6, "drive": 2.2, "peak": 0.76},
    "S": {"crack": 0.8, "knock": 0.8, "thump": 0.3, "drive": 2.2, "peak": 0.74},
    "D": {"crack": 0.3, "knock": 0.45, "thump": 0.0, "drive": 1.5, "peak": 0.68},
    "W": {"crack": 0.3, "knock": 0.45, "thump": 0.0, "drive": 1.5, "peak": 0.68},
}


def crack(seconds, seed, low=1800):
    return level(biquad(noise(seconds, 0.0022, seed, attack=0.0002), "high", low))


def punch(x, note, amounts):
    n = len(x) / SR
    out = level(x)
    low = note
    while low > 50:  # the thump and the knock sit in the low end, whatever the take's note
        low -= 12
    mix(out, crack(0.014, 91), amounts["crack"])
    mix(out, level(osc(0.07, drop(hz(low + 24), 3.2, 0.006), 0.016, attack=0.0004)), amounts["knock"])
    if amounts["thump"]:
        mix(out, level(osc(min(n, 0.18), drop(hz(low + 12), 2.0, 0.012), 0.045, attack=0.001)), amounts["thump"])
    out = drive(level(out), amounts["drive"])
    fade = int(0.035 * SR)
    top = amounts["peak"] / max(map(abs, out))
    return [v * top * min(1.0, (len(out) - i) / fade) for i, v in enumerate(out)]


# The mouse's sounds, which the game plays on a press which met its note: an iron parry, the click which
# lands a blow, and the low boom laid under every hit as the hype climbs
def iron_parry(info):
    """Iron on iron: a crack, a short ragged ring on inharmonic partials of the track's high note, a knock."""
    n = 0.3
    out = silence(n)
    f = hz(info["cym"])
    for ratio, gain, decay in ((1.0, 1.0, 0.07), (1.47, 0.8, 0.055), (2.09, 0.6, 0.04), (2.56, 0.45, 0.03),
                               (0.5, 0.5, 0.09)):
        mix(out, osc(n, f * ratio, decay, attack=0.0003), gain * 0.35)
    mix(out, level(clip("knife", 0.12, 1.4, 0.04)), 0.5)
    mix(out, level(clip("chop", 0.14, 1.0, 0.04)), 0.7)
    return punch(out, info["kick"], {"crack": 0.9, "knock": 0.8, "thump": 0.35, "drive": 2.0, "peak": 0.74})


def connect_blow(info):
    """The click of a blow landing: a chop, wet, with the track's root slammed under it."""
    n = 0.32
    out = silence(n)
    mix(out, splat(n, (("chop", 0.0, 0.85, 1.0), ("squishsplat", 0.008, 1.1, 0.8), ("crunch", 0.0, 1.3, 0.5)),
                   low=70, high=8000), 0.8)
    mix(out, boom(n, info["kick"], 0.09, 4.0, 0.008), 1.0)
    return punch(out, info["kick"], {"crack": 0.7, "knock": 0.9, "thump": 0.5, "drive": 2.4, "peak": 0.76})


def hype_boom(info):
    """Only the bottom: it adds weight under a hit without covering it."""
    x = drive(boom(0.3, info["kick"], 0.075, 2.6, 0.012), 1.4)
    fade = int(0.05 * SR)
    top = 0.3 / max(map(abs, x))
    return [v * top * min(1.0, (len(x) - i) / fade) for i, v in enumerate(x)]


IMPACTS = {"parry": iron_parry, "connect": connect_blow, "boom": hype_boom}


def installed(track, key, n, variant=0):
    """A take as the game plays it."""
    return punch(take(track, key, n, variant)[1], target(track, key), PUNCH[key])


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
    played = 0
    for at, band in hits:
        x = takes["ASDW"[band - 1]]
        if band >= 3:  # D and W: their variants in turn
            x = x[played % len(x)]
            played += 1
        else:
            x = x[0]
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


def four(hits):
    """W is no drum: the picker and the report give it every fourth hit."""
    return [(t, 4 if i % 4 == 3 else b) for i, (t, b) in enumerate(hits)]


def settled(track, key):
    return D_PICKED[track] if key == "D" else SETTLED[key]


def picker():
    data = []
    print("%-11s %-18s %9s %5s %7s %6s" % ("track", "take", "dominant", "note", "target", "cents"))
    for track, info in TRACKS.items():
        start, music, hits = snippet(track)
        hits = four(hits)
        entry = {"id": track, "title": "%s: %s.wav" % (info["title"], track), "key": info["key"],
                 "start": round(start, 1), "music": uri(music),
                 "hits": [[round(t, 3), b] for t, b in hits], "keys": []}
        made = {}
        for key, _, band, drum in KEYS:
            takes = []
            for n in range(1, 6) if key == "W" else (settled(track, key),):
                data_uris = []
                for v in range(VARIANTS if key in CUT_KEYS else 1):
                    name, x = take(track, key, n, v)
                    made.setdefault((key, n), []).append(x)
                    f, note, cents = pitch_report(x, target(track, key))
                    print("%-11s %s%d.%d %-13s %7.1f Hz %5s %7s %+6.0f" % (
                        track, key, n, v + 1, name, f, note, note_name(target(track, key)), cents))
                    wav = wav_bytes(x)
                    stem = "%s_%d%s.wav" % (key, n, "_v%d" % (v + 1) if key in CUT_KEYS else "")
                    save(os.path.join(OUT, "rhythm_keys", track, stem), wav)
                    data_uris.append(uri(wav))
                takes.append({"n": n, "name": name, "data": data_uris})
            entry["keys"].append({"key": key, "band": band, "drum": drum, "settled": key != "W",
                                  "note": note_name(target(track, key)), "takes": takes})
        data.append(entry)
        for n in range(1, 6):
            takes = {k: made[(k, settled(track, k))] for k in "ASD"}
            takes["W"] = made[("W", n)]
            over, peak = against_music(music, hits, takes)
            print("%s, W #%d with A, S and D on the snippet (%.0f s, %d hits): %+.1f dB over the music, "
                  "peak of the mix %.2f" % (track, n, start, len(hits), over, peak))
    page = PAGE.replace("/*DATA*/", json.dumps(data)).replace("/*INSTALLED*/", str(W_INSTALLED))
    save(os.path.join(OUT, "rhythm_keys.html"), page.encode("utf-8"))
    print(os.path.join(OUT, "rhythm_keys.html"))


PAGE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Sound picker: rhythm keys, round 5</title>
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
<h1>Pick the W sound, round 5</h1>
<p>A, S and D are settled. Pick W, the fourth string, for each track: five soft cuts like D's at a note of their own,
each in three slight variants played in turn. The game has #/*INSTALLED*/ until you pick. <b>&#9654; on the track</b>
plays 12 s of the music with a key on each hit, W on every fourth; <b>&#9654; fast run</b> plays five in quick succession.
You can also press W, A, S, D yourself. Choices are saved in this browser; end with <b>Copy my picks</b>.</p>
<div id="list"></div></main>
<footer><button class="go" id="copy">Copy my picks</button><button id="stop">Stop</button>
<label>Music <input type="range" id="music" min="0" max="1" step="0.05" value="0.45"></label>
<label>Keys <input type="range" id="keys" min="0" max="1" step="0.05" value="0.85"></label>
<span id="count"></span><textarea id="out" readonly></textarea></footer>
<script>
const DATA=/*DATA*/, KEY="stealth-rhythm-key-picks-5", INSTALLED=/*INSTALLED*/;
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
const heard=(track,key)=>picked(track,key)||INSTALLED;
const sounds=(key,n)=>key.takes.find(t=>t.n===n).data;
let turn=0;
const next=list=>list[turn++%list.length];
async function onTrack(track,key,n){stopAll();current=track;audio();
  const use=track.keys.map(k=>sounds(k,k===key?n:heard(track,k)));
  await Promise.all([track.music,...use.flat()].map(load));stopAll();turn=0;
  const t=ctx.currentTime+0.1;play(track.music,musicGain,t);
  for(const [at,band] of track.hits){const i=track.keys.findIndex(k=>k.band===band);play(next(use[i]),keyGain,t+at)}}
async function run(track,data){stopAll();current=track;audio();await Promise.all(data.map(load));turn=0;
  const t=ctx.currentTime+0.05;for(let i=0;i<5;i++)play(next(data),keyGain,t+i*0.3)}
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
      row.append(el("button",{onclick:()=>{current=track;audio();play(next(take.data),keyGain,0)}},"\\u25B6 alone"),
        el("button",{onclick:()=>onTrack(track,key,take.n)},"\\u25B6 on the track"),
        el("button",{onclick:()=>run(track,take.data)},"\\u25B6 fast run"));
      if(!key.settled)row.append(el("button",{onclick:()=>{for(const t of DATA)st[t.id+" "+key.key]=take.n;save()}},"use #"+take.n+" for every track"));
      box.append(row)}
    list.append(box)}
}
document.addEventListener("keydown",e=>{const k=current.keys.find(k=>k.key===e.key.toUpperCase());
  if(k&&!e.repeat&&!e.ctrlKey&&!e.metaKey){audio();play(next(sounds(k,heard(current,k))),keyGain,0)}});
music.oninput=keys.oninput=volumes;stop.onclick=stopAll;
copy.onclick=async()=>{const t="Rhythm key picks (W): "+DATA.map(tr=>tr.id+"="+tr.keys.filter(k=>!k.settled).map(k=>picked(tr,k)||"-").join(",")).join(" ");
  out.value=t;out.style.display="block";out.select();
  let ok=false;try{await navigator.clipboard.writeText(t);ok=true}catch(e){try{ok=document.execCommand("copy")}catch(_){}}
  copy.textContent=ok?"Copied":"Select the text and copy";setTimeout(()=>copy.textContent="Copy my picks",2000)};
refresh();
</script></body></html>
"""


def install(picks):
    chosen = dict(part.split("=") for part in picks.split())
    for track in TRACKS:
        number = chosen.pop(track, "")
        w = W_INSTALLED if number in ("", "-") else int(number)
        for key, name, _, _ in KEYS:
            for v in range(VARIANTS if key in CUT_KEYS else 1):
                path = os.path.join(AUDIO, "key_%s_%s%s.wav" % (track, name, "_%d" % (v + 1) if v else ""))
                save(path, wav_bytes(installed(track, key, w if key == "W" else settled(track, key), v)))
                print(path)
        for name, make in IMPACTS.items():
            path = os.path.join(AUDIO, "key_%s_%s.wav" % (track, name))
            save(path, wav_bytes(make(TRACKS[track])))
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
