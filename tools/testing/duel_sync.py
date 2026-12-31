"""Measures what the engine really played in an instrument duel: are the stems in step, at their volumes,
and how loud is it.

Record a run of duel_test.lua with OpenAL Soft's wave driver, then (with numpy):
    ALSOFT_CONF=<ini naming [wave] file> ALSOFT_DRIVERS=wave RTX_DUEL_LOG=duel.log ... run.ps1 ...
    python tools/testing/duel_sync.py <duel.log> <heard.wav>
The wave file's rate must be the stems' (44100).

For every slice of the log the recording is matched by least squares to featured * a + rest * b, with a lag
searched for each separately. In step means both lags are equal, and equal for every slice.
"""
import os
import sys
import wave

import numpy as np

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
STEMS = os.path.join(ROOT, "game", "assets", "music", "stems")
LAYERS = ["drums", "bass", "guitar", "piano", "other", "vocals"]
EDGE = 0.005


def load(path):
    with wave.open(path) as f:
        rate = f.getframerate()
        data = np.frombuffer(f.readframes(f.getnframes()), np.int16).reshape(-1, f.getnchannels())
    return data.astype(np.float32) / 32768, rate


def db(x):
    return 20 * np.log10(np.sqrt(np.mean(np.square(x, dtype=np.float64))) + 1e-12)


def main(log, heard_path):
    heard, rate = load(heard_path)
    slices = []
    for line in open(log):
        w = line.split()
        if w and w[0] == "slice":
            slices.append(dict(kind=w[1], at=float(w[2]), start=float(w[3]), len=float(w[4]), part=w[5], track=w[8]))
    cache = {}

    def layers(s):
        stems = cache.setdefault(s["track"], {n: load(os.path.join(STEMS, s["track"], n + ".wav"))[0] for n in LAYERS})
        first = round(s["start"] * rate)
        length = round((s["at"] + s["len"]) * rate) - round(s["at"] * rate)
        ramp = int(round(EDGE * rate))
        fade = np.minimum(1, np.minimum(np.arange(length), length - np.arange(length)) / ramp).astype(np.float32)
        part = stems[s["part"]][first:first + length]
        rest = sum(stems[n][first:first + length] for n in LAYERS if n != s["part"])
        return part * fade[:len(part), None], rest * fade[:len(rest), None]

    # where the stream's time 0 is in the recording: the first slice's backing, anywhere in it
    s = slices[0]
    part, rest = layers(s)
    want = (0.8 * part + 0.6 * rest)[:, 0][:rate]
    hay = heard[:, 0]
    n = 1 << int(np.ceil(np.log2(len(hay) + len(want))))
    corr = np.fft.irfft(np.fft.rfft(hay, n) * np.conj(np.fft.rfft(want, n)), n)[:len(hay) - len(want)]
    # its echo is the same audio again: the earliest of the equal matches is the slice itself
    origin = int(np.nonzero(corr > 0.999 * corr.max())[0][0])
    origin = origin - 8 + int(np.argmax(corr[origin - 8:origin + 24])) - round(s["at"] * rate)

    print("slice kind    part    lag featured / rest (samples)   gains featured / rest   residual")
    lags, ratios, whole = [], [], []
    for i, s in enumerate(slices):
        part, rest = layers(s)
        at = origin + round(s["at"] * rate)
        if at + len(part) + 64 > len(heard):
            break
        inner = slice(rate // 50, len(part) - rate // 50)
        best = None
        # in turn: each layer's lag with the other held, twice over
        lag = [0, 0]
        for _ in range(2):
            for k in (0, 1):
                scores = []
                for d in range(-32, 33):
                    tried = list(lag)
                    tried[k] = d
                    basis = []
                    for layer, shift in zip((part, rest), tried):
                        basis.append(np.roll(layer, shift, axis=0)[inner].ravel())
                    a = np.stack(basis, 1).astype(np.float64)
                    target = heard[at:at + len(part)][inner].ravel().astype(np.float64)
                    gains = np.linalg.solve(a.T @ a, a.T @ target)
                    scores.append((float(np.sum((a @ gains - target) ** 2)), d, gains, target, a))
                err, lag[k], gains, target, a = min(scores, key=lambda x: x[0])
                best = (gains, db(a @ gains - target) - db(target))
        gains, residual = best
        lags.append(tuple(lag))
        ratios.append(gains[0] / gains[1])
        whole.append(heard[at:at + len(part)])
        print("%4d  %-7s %-7s %6d / %-6d                 %.3f / %.3f            %.1f dB"
              % (i, s["kind"], s["part"], lag[0], lag[1], gains[0], gains[1], residual))
    x = np.concatenate(whole)
    print("\n%d slices. Layer lag difference: %d samples at most. Drift across slices: %d samples."
          % (len(lags), max(abs(a - b) for a, b in lags), max(a for a, _ in lags) - min(a for a, _ in lags)))
    print("Featured / rest, mean %.3f (0.8 / 0.6 = 1.333)" % np.mean(ratios))
    print("Recorded mix: %.1f dB RMS, peak %.3f, %.3f%% of samples at full scale"
          % (db(x), np.abs(x).max(), 100 * np.mean(np.abs(x) >= 0.9999)))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
