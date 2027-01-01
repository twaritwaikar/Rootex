"""The fight's three sounds, tuned to each combat track: the parry, the enemy batting a blow back (connect) and
the hype's boom under them. CC0 recordings under game/assets/downloads (RECORDINGS; credits in audio/CREDITS.md)
with a synthesised boom and pitched bodies. Standard library only, plus ffmpeg.

    python game/stealth/tools/gen_rhythm_sfx.py
        writes game/stealth/audio/key_<track>_<parry|connect|boom>.wav. Then run build_level.py, which gives the
        levels their voices.
"""
import array
import functools
import io
import math
import os
import random
import subprocess
import sys
import wave

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
AUDIO = os.path.join(ROOT, "game/stealth/audio")
DOWNLOADS = os.path.join(ROOT, "game/assets/downloads")
SR = 44100
TAU = 2 * math.pi
# The key of each combat track, measured from its audio (energy per semitone against the major and minor
# key profiles): kick = root of the track, snare = a note of its chord in the middle, cym = high, top = the fifth.
# battle.wav sits between D minor (bass) and A minor (melody): A and E belong to both.
TRACKS = {
    "battle": {"title": "Fights", "key": "D minor, A in the melody", "kick": 33, "snare": 57, "cym": 81, "top": 76},
    "boss": {"title": "Bosses", "key": "D minor", "kick": 38, "snare": 57, "cym": 86, "top": 81},
    "boss_final": {"title": "Last boss", "key": "C minor", "kick": 36, "snare": 55, "cym": 84, "top": 79},
}


def hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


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


def main():
    for track, info in TRACKS.items():
        for name, make in IMPACTS.items():
            path = os.path.join(AUDIO, "key_%s_%s.wav" % (track, name))
            save(path, wav_bytes(make(info)))
            print(path)


if __name__ == "__main__":
    main()
