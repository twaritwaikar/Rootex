"""Installs the hero's cheers, one to each hype level, for battle/sfx.lua.

    python game/stealth/tools/install_cheers.py <folder>

The folder holds one 16 bit WAV per level, its name starting with the level ("1-...wav" to "8-...wav"). Each is
levelled to the same loudness, so that a soft "hmmm" is heard as well as a shout, and written as stereo (which
RTX.LayeredAudio needs) to game/assets/sfx/cheer_<level>.wav, which git ignores: the
voice is a cloned one and is never committed.
"""
import array
import glob
import math
import os
import sys
import wave

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
# Full scale is 1. LOUDNESS: the RMS each clip is brought to, over its sounding parts; PEAK: no sample goes over
LOUDNESS, PEAK = 0.17, 0.89


def loudness(samples, channels, rate):
    """RMS over the 20 ms blocks which are not near silence, and the peak; both of full scale."""
    step = channels * rate // 50
    blocks = [samples[i:i + step] for i in range(0, len(samples), step)]
    powers = [(sum(s * s for s in block), len(block)) for block in blocks]
    loudest = max(power / n for power, n in powers)
    heard = [(power, n) for power, n in powers if power / n > loudest / 100]  # within 20 dB of the loudest
    rms = math.sqrt(sum(power for power, _ in heard) / sum(n for _, n in heard))
    return rms / 32768, max(map(abs, samples)) / 32768


for level in range(1, 9):
    found = glob.glob(os.path.join(sys.argv[1], "%d-*.wav" % level))
    if len(found) != 1:
        sys.exit("level %d: wanted one file, found %d" % (level, len(found)))
    with wave.open(found[0], "rb") as clip:
        channels, rate = clip.getnchannels(), clip.getframerate()
        assert clip.getsampwidth() == 2, found[0] + " is not 16 bit"
        samples = array.array("h", clip.readframes(clip.getnframes()))
    rms, peak = loudness(samples, channels, rate)
    gain = min(LOUDNESS / rms, PEAK / peak)  # a plain gain, held back where the peak would pass PEAK
    samples = array.array("h", (int(round(s * gain)) for s in samples))
    after = loudness(samples, channels, rate)
    if channels == 1:
        stereo = array.array("h", bytes(4 * len(samples)))
        stereo[0::2] = stereo[1::2] = samples
        samples = stereo
    path = os.path.join(ROOT, "game", "assets", "sfx", "cheer_%d.wav" % level)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with wave.open(path, "wb") as out:
        out.setnchannels(2)
        out.setsampwidth(2)
        out.setframerate(rate)
        out.writeframes(samples.tobytes())
    print("%s: rms %.3f -> %.3f, peak %.3f -> %.3f, gain %.2f" % (os.path.basename(found[0]), rms, after[0], peak,
                                                                  after[1], gain))
