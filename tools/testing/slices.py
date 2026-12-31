"""Plays vertical slices of the stealth game and judges them: errors, goals, frame time, audio.

    python tools/testing/slices.py boot stealth combat chapter:raid --out DIR

Audio is the game's own output, written to a WAV by OpenAL Soft (nothing is heard on the speakers).
"""
import argparse, array, json, math, os, re, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CHAPTERS = ["raid", "study", "ch3_weak_island", "ch4_diamond"]
SLICES = {  # seconds, goals which must be logged
    "boot": (50, ["opening", "menu", "level"]),
    "stealth": (30, ["battle"]),
    "combat": (90, ["battle", "battle_over"]),
    "chapter": (150, ["battle_over", "goal_reached"]),
}
BIN = 0.05  # seconds per loudness value


def read_wav(path):
    data = open(path, "rb").read()
    fmt = data.find(b"fmt ")
    channels = int.from_bytes(data[fmt + 10:fmt + 12], "little")
    rate = int.from_bytes(data[fmt + 12:fmt + 16], "little")
    bits = int.from_bytes(data[fmt + 22:fmt + 24], "little")
    start = data.find(b"data", fmt) + 8  # the size there is unset when the game is killed
    assert bits == 16, "expected 16 bit audio, got %d" % bits
    body = data[start:]
    samples = array.array("h", body[:len(body) // 2 * 2])
    return samples, rate, channels


def envelope(samples, rate, channels, seconds=BIN):
    n = int(rate * seconds) * channels
    out = []
    for i in range(0, len(samples) - n + 1, n):
        chunk = samples[i:i + n:7]  # thinned: loudness does not need every sample
        out.append(math.sqrt(sum(s * s for s in chunk) / len(chunk)) / 32768)
    return out


RATE = 4000  # waveform matching works on mono audio thinned to this rate


def snippet(samples, rate, channels, start, seconds):
    """Mono audio from `start`, box-averaged to RATE, wrapping around the end as a loop does."""
    total = len(samples) // channels
    out = []
    for k in range(int(seconds * RATE)):
        a, b = int((start + k / RATE) * rate), int((start + (k + 1) / RATE) * rate)
        out.append(sum(samples[(i % total) * channels] + samples[(i % total) * channels + channels - 1]
                       for i in range(a, b)) / (2 * (b - a)))
    return out


def match_waveform(heard, track, position, reach=1.5):
    """Best correlation of a short capture with the track, near where playback should be."""
    wide = snippet(*track, position - reach, 2 * reach + len(heard) / RATE)
    n, mean = len(heard), sum(heard) / len(heard)
    a = [x - mean for x in heard]
    norm = math.sqrt(sum(x * x for x in a))

    def score(lag, step):
        b = wide[lag:lag + n:step]
        total = sum(b)
        spread = sum(y * y for y in b) - total * total / len(b)
        return sum(x * y for x, y in zip(a[::step], b)) / (norm / math.sqrt(step) * math.sqrt(spread)) if spread > 0 and norm else 0.0

    return max(score(lag, 1) for lag in range(len(wide) - n))


def db(value):
    return 20 * math.log10(value) if value > 1e-6 else -120.0


def correlation(a, b):
    ma, mb = sum(a) / len(a), sum(b) / len(b)
    da, dbb = [x - ma for x in a], [x - mb for x in b]
    norm = math.sqrt(sum(x * x for x in da) * sum(x * x for x in dbb))
    return sum(x * y for x, y in zip(da, dbb)) / norm if norm else 0.0


def run(name, mix, out):
    kind, _, chapter = name.partition(":")
    chapter = chapter or "raid"
    seconds, _ = SLICES[kind]
    tag = "%s-%s-%s" % (kind, chapter, mix)
    log, wav, ini = [os.path.join(out, tag + e) for e in (".events", ".wav", ".alsoft.ini")]
    for path in (log, wav):
        if os.path.exists(path):
            os.remove(path)
    with open(ini, "w") as f:
        f.write("[general]\ndrivers = wave\nsample-type = int16\nfrequency = 48000\nchannels = stereo\n[wave]\nfile = %s\n" % wav)
    scene = "opening" if kind == "boot" else chapter
    env = dict(os.environ, ALSOFT_CONF=ini, ALSOFT_DRIVERS="wave", RTX_SLICE=kind, RTX_SLICE_MIX=mix,
               RTX_SLICE_LOG=log, RTX_SLICE_GOAL="game/stealth/scripts/levels/%s.lua" % chapter)
    if kind == "boot":
        env.update(RTX_CINEMATIC="1", RTX_MENU="1")
    shots = ",".join(str(s) for s in range(10, seconds, max(10, seconds // 6)))
    command = ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "tools/testing/run.ps1",
               "-Tag", tag, "-OutDir", out, "-Scene", "game/stealth/scenes/%s.scene.json" % scene,
               "-TestScript", "tools/testing/slice_driver.lua", "-Seconds", str(seconds), "-Shots", shots]
    process = subprocess.Popen(command, cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    # Line the two clocks up: the WAV grows in real time, and each log line carries the game's clock
    starts, offsets, seen = [], [], 0
    while process.poll() is None:
        now = time.time()
        if os.path.exists(wav) and os.path.getsize(wav) > 4096:
            starts.append(now - (os.path.getsize(wav) - 68) / (48000 * 4))
        if os.path.exists(log):
            lines = open(log).read().split("\n")[:-1]
            if len(lines) > seen:
                offsets.append(now - float(lines[-1].split()[0]))
                seen = len(lines)
        time.sleep(0.02)
    output = process.stdout.read()
    events = [line.split() for line in open(log)] if os.path.exists(log) else []
    median = lambda v: sorted(v)[len(v) // 2] if v else 0.0
    shift = (min(offsets) if offsets else 0.0) - median(starts)  # game clock + shift = seconds into the WAV
    return {"code": process.returncode, "output": output, "wav": wav, "shift": shift, "scene": scene,
            "events": [(float(e[0]) + shift, e[1], e[2] if len(e) > 2 else "") for e in events]}


def tracks(scene):
    """Music name -> file, as the scene wires it."""
    found = {}

    def walk(node):
        if node.get("name", "").startswith("Music_"):
            found[node["name"][6:]] = node["entity"]["components"]["MusicComponent"]["audio"]
        for child in node.get("children", []):
            walk(child)

    walk(json.load(open(os.path.join(ROOT, "game/stealth/scenes/%s.scene.json" % scene))))
    return found


def align(result):
    """Sharpens the clock shift: the one which puts the most onsets just after a sound request."""
    env = envelope(*read_wav(result["wav"]), 0.01)
    onsets = [i * 0.01 for i in range(10, len(env))
              if db(env[i]) > -50 and all(db(v) <= -50 for v in env[i - 10:i])]
    asked = [t for t, kind, name in result["events"] if kind == "sound" and name != "footstep"]
    if not onsets or not asked:
        return 0.0
    matched = lambda d: sum(any(-0.03 <= x - (t + d) <= 0.06 for t in asked) for x in onsets)
    best = max((i / 100 for i in range(-150, 151)), key=lambda d: (matched(d), -abs(d)))
    result["events"] = [(t + best, k, v) for t, k, v in result["events"]]
    return best


def check_frames(result):
    frames = sorted(float(v) for _, kind, v in result["events"] if kind == "frame")
    if len(frames) < 100:
        return ["too few frames measured (%d)" % len(frames)], "no frame data"
    p99, worst = frames[int(len(frames) * 0.99)], frames[-1]
    fails = []
    if p99 > 16.7:
        fails.append("99th percentile frame %.1f ms is over 16.7" % p99)
    if worst > 250:
        fails.append("stall of %.0f ms outside loading" % worst)
    return fails, "p99 %.1f ms, worst %.0f ms" % (p99, worst)


def check_sfx(result):
    samples, rate, channels = read_wav(result["wav"])
    env = envelope(samples, rate, channels, 0.01)
    fails, loud = [], []
    events = result["events"]
    for t, kind, name in events:
        if kind == "sound" and name != "footstep" and t + 0.2 < len(env) * 0.01:
            window = env[max(int((t - 0.05) / 0.01), 0):int((t + 0.15) / 0.01)]
            if not window or db(max(window)) < -50:
                fails.append("no audio within 150 ms of sound '%s' at %.2f s" % (name, t))
            else:
                loud.append(db(max(window)))
        if kind == "input" and not any(k == "sound" and -0.05 <= u - t <= 0.5 for u, k, _ in events):
            fails.append("input %s at %.2f s made no sound" % (name, t))
    return fails, sorted(loud)[len(loud) // 2] if loud else None


def check_music(result):
    samples, rate, channels = read_wav(result["wav"])
    env = envelope(samples, rate, channels)
    files = tracks(result["scene"]) if result["scene"] != "opening" else {}
    fails, levels, notes, cache = [], [], [], {}
    changes = [(t, v) for t, k, v in result["events"] if k in ("music", "scene")]
    for i, (t, name) in enumerate(changes):
        end = changes[i + 1][0] if i + 1 < len(changes) else len(env) * BIN
        # The scene's own wiring: opening and menu have theirs
        kind = [v for u, k, v in result["events"] if k == "scene" and u <= t + 0.5]
        kind = kind[-1] if kind else "level"
        wired = tracks({"opening": "opening", "menu": "menu"}.get(kind, result["scene"])) if kind != "level" or result["scene"] != "opening" else tracks("raid")
        if name not in wired or end - t < 8:
            continue
        heard = env[int((t + 2) / BIN):int(min(end - 0.3, t + 32) / BIN)]
        if len(heard) < 100:
            continue
        path = wired[name]
        if path not in cache:
            cache[path] = read_wav(os.path.join(ROOT, path))
        levels.append(db(sum(heard) / len(heard)))
        # three moments of the stretch, each looked for where the track should be by then
        length = min(end - t, 32) - 2.5
        # one section of the track, looped, if the driver said so
        part = next((v for u, k, v in result["events"] if k == "section" and name == "battle" and u >= t - 1), None)
        first, last = map(float, part.split(":")) if part else (0.0, 0.0)
        place = lambda at: first + (at - t) % (last - first) if part else at - t
        scores = sorted(match_waveform(snippet(samples, rate, channels, at, 0.2), cache[path], place(at))
                        for at in (t + 2 + length * f for f in (0.1, 0.45, 0.8)))
        best = scores[1]
        notes.append("%s=%.2f" % (os.path.basename(path), best))
        if best < 0.8:
            fails.append("music from %.1f s does not match %s alone (match %.2f): wrong or doubled" % (t, path, best))
        if db(min(sum(heard[j:j + 60]) / 60 for j in range(0, len(heard) - 60, 20))) < -60:
            fails.append("3 s of silence while '%s' should play, from %.1f s" % (name, t))
    clipped = sum(1 for s in samples[::3] if abs(s) >= 32700) / max(len(samples[::3]), 1)
    if clipped > 0.001:
        fails.append("clipping: %.2f%% of samples at full scale" % (clipped * 100))
    if not notes:
        fails.append("no stretch of music long enough to identify")
    return fails, sum(levels) / len(levels) if levels else None, ", ".join(notes)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("slices", nargs="+", help="boot, stealth, combat, chapter:<%s>" % "|".join(CHAPTERS))
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    failed = False
    for name in args.slices:
        # Two passes, so that effects and music can each be heard alone
        sfx, music = run(name, "sfx", out), run(name, "music", out)
        fails = []
        if os.path.exists(sfx["wav"]):
            correction = align(sfx)
            # the music pass has no onsets to go by: it starts the same way, so it takes the same correction
            music["events"] = [(t + correction, k, v) for t, k, v in music["events"]]
        for label, result in (("sfx pass", sfx), ("music pass", music)):
            if result["code"]:
                fails.append("%s: crash, dialog or failed capture (see %s)" % (label, out))
            if "error lines in the log" in result["output"]:
                fails.append("%s: errors in the game log" % label)
            goals = {v for _, k, v in result["events"] if k == "goal"}
            missing = [g for g in SLICES[name.partition(":")[0]][1] if g not in goals]
            if missing:
                fails.append("%s: never reached %s" % (label, ", ".join(missing)))
        frame_fails, frame_note = check_frames(music)
        sfx_fails, sfx_level = check_sfx(sfx) if os.path.exists(sfx["wav"]) else (["no audio captured"], None)
        music_fails, music_level, match = check_music(music) if os.path.exists(music["wav"]) else (["no audio captured"], None, "")
        fails += frame_fails + sfx_fails[:8] + music_fails
        balance = ""
        if sfx_level is not None and music_level is not None:
            balance = "effects peak %.0f dB, music %.0f dB" % (sfx_level, music_level)
            if sfx_level < music_level + 3:
                fails.append("effects are drowned by music (%s)" % balance)
        failed |= bool(fails)
        print("%s %s | %s | %s | track match %s" % ("FAIL" if fails else "PASS", name, frame_note, balance, match))
        for line in fails:
            print("   - " + line)
    print("screenshots, logs and audio in " + out)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
