"""Installs the hero's cheers, one to each hype level, for battle/sfx.lua.

    python game/stealth/tools/install_cheers.py <folder>

The folder holds one 16 bit WAV per level, its name starting with the level ("1-...wav" to "8-...wav"). Each is
written as stereo (which RTX.LayeredAudio needs) to game/assets/sfx/cheer_<level>.wav, which git ignores: the
voice is a cloned one and is never committed.
"""
import array
import glob
import os
import sys
import wave

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))

for level in range(1, 9):
    found = glob.glob(os.path.join(sys.argv[1], "%d-*.wav" % level))
    if len(found) != 1:
        sys.exit("level %d: wanted one file, found %d" % (level, len(found)))
    with wave.open(found[0], "rb") as clip:
        channels, rate = clip.getnchannels(), clip.getframerate()
        assert clip.getsampwidth() == 2, found[0] + " is not 16 bit"
        samples = array.array("h", clip.readframes(clip.getnframes()))
    if channels == 1:
        stereo = array.array("h", bytes(4 * len(samples)))
        stereo[0::2] = stereo[1::2] = samples
        samples = stereo
    path = os.path.join(ROOT, "game", "assets", "sfx", "cheer_%d.wav" % level)
    with wave.open(path, "wb") as out:
        out.setnchannels(2)
        out.setsampwidth(2)
        out.setframerate(rate)
        out.writeframes(samples.tobytes())
    print(path, "<-", os.path.basename(found[0]))
