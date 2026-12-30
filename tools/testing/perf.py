"""Frame times of free roam and a fight, per pass and system, with hitches, shaking and a Chrome trace.

    python tools/testing/perf.py --out DIR [--tag NAME] [--scene ch4_diamond] [--window 0,0,3840,2054]
    python tools/testing/perf.py --report DIR/NAME.perf      (an existing log again)

Runs the built game with RTX_PERF set and tools/testing/perf_driver.lua playing it. Writes NAME.perf
(one line a frame), NAME.perf.events and NAME.trace.json (open in chrome://tracing or ui.perfetto.dev),
and prints the report. Any other game or build running at the same time skews the times.
"""
import argparse
import collections
import json
import os
import subprocess

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
# Milliseconds of the 16.7 a frame has at 60 Hz, p99, at 3840x2054 on the development laptop
BUDGETS = {
    "gpu:frame": 13.0, "gpu:Reflection": 1.5, "gpu:LampShadows": 1.5, "gpu:Shadow": 1.0, "gpu:Basic": 5.0,
    "gpu:Alpha": 1.0, "gpu:PostProcessSystem": 4.0, "gpu:UISystem": 1.0,
    "cpu:ScriptSystem": 2.0, "cpu:RenderSystem": 6.0, "cpu:AnimationSystem": 1.5, "cpu:PhysicsSystem": 1.0,
    "cpu:UISystem": 1.0, "cpu:AudioSystem": 0.5,
}
HITCH = 25.0  # ms


def read(path):
    """Frames as dicts: t, total, cpu and gpu {name: (start, ms)}, pos {name: (x, y, z)}."""
    frames = []
    with open(path) as f:
        for line in f:
            frame = {"cpu": {}, "gpu": {}, "pos": {}}
            for field in line.split():
                key, _, value = field.partition("=")
                kind, _, name = key.partition(":")
                if not value:
                    continue
                if kind in ("cpu", "gpu"):
                    frame[kind][name] = tuple(float(v) for v in value.split(","))
                elif kind == "pos":
                    frame[kind][name] = tuple(float(v) for v in value.split(","))
                else:
                    frame[key] = float(value)
            if "total" in frame:
                frames.append(frame)
    events = []
    if os.path.exists(path + ".events"):
        with open(path + ".events") as f:
            events = [(float(t), phase, float(kb)) for t, phase, kb in (l.split() for l in f if len(l.split()) == 3)]
    i = 0
    for frame in frames:
        while i + 1 < len(events) and events[i + 1][0] <= frame["t"]:
            i += 1
        frame["phase"], frame["lua"] = (events[i][1], events[i][2]) if events else ("?", 0.0)
    return frames


def percentile(values, p):
    values = sorted(values)
    return values[min(len(values) - 1, int(len(values) * p))] if values else 0.0


def stats(values):
    return "p50 %6.2f  p99 %6.2f  max %7.2f" % (percentile(values, 0.5), percentile(values, 0.99), max(values or [0]))


def shaking(frames):
    """Per tracked thing: how often it turns back on itself from one frame to the next, moving by more
    than a millimetre both ways. Smooth motion does so rarely; trembling does in most frames."""
    count, moved = collections.Counter(), collections.Counter()
    last = {}
    for frame in frames:
        for name, p in frame["pos"].items():
            scale = 1.0 if name != "look" else 3.0  # a direction, compared at 3 m
            p = tuple(v * scale for v in p)
            if name in last:
                before, step = last[name]
                delta = tuple(a - b for a, b in zip(p, before))
                size = sum(d * d for d in delta) ** 0.5
                if step and 0.001 < size < 0.5:
                    moved[name] += 1
                    size_before = sum(d * d for d in step) ** 0.5
                    if 0.001 < size_before < 0.5 and sum(a * b for a, b in zip(delta, step)) < -0.5 * size * size_before:
                        count[name] += 1
                last[name] = (p, delta)
            else:
                last[name] = (p, None)
    return {n: (count[n], moved[n]) for n in moved}


def report(path):
    frames = read(path)
    if not frames:
        raise SystemExit("no frames in " + path)
    # The first seconds of play load things
    groups = collections.OrderedDict()
    for f in frames:
        phase = "battle" if f["phase"].startswith("battle") else f["phase"]
        groups.setdefault(phase, []).append(f)
    for phase, group in groups.items():
        if phase not in ("roam", "battle"):
            continue
        total = [f["total"] for f in group]
        print("\n== %s: %d frames, %.0f fps mean" % (phase, len(group), 1000 * len(total) / sum(total)))
        print("  %-28s %s" % ("frame", stats(total)))
        names = sorted({(k, n) for f in group for k in ("gpu", "cpu") for n in f[k]})
        for kind, name in names:
            values = [f[kind].get(name, (0, 0))[1] for f in group]
            if percentile(values, 0.99) < 0.15 and max(values) < 2.0:
                continue
            budget = BUDGETS.get(kind + ":" + name)
            over = "  OVER budget %.1f" % budget if budget and percentile(values, 0.99) > budget else ""
            print("  %-28s %s%s" % (kind + ":" + name, stats(values), over))
        jumps = [f for f in group if f["total"] > HITCH]
        print("  hitches over %.0f ms: %d" % (HITCH, len(jumps)))
        for f in sorted(jumps, key=lambda f: -f["total"])[:8]:
            worst = sorted([(ms, k + ":" + n) for k in ("cpu", "gpu") for n, (_, ms) in f[k].items()], reverse=True)[:4]
            print("    t %7.2f %7.1f ms %-16s %s" % (f["t"], f["total"], f["phase"],
                                                    ", ".join("%s %.1f" % (n, ms) for ms, n in worst)))
        uneven = sum(1 for a, b in zip(group, group[1:]) if abs(a["total"] - b["total"]) > max(4.0, 0.5 * a["total"]))
        print("  uneven pacing (next frame differs by over half): %.1f%%" % (100.0 * uneven / len(group)))
        for name, (turns, moving) in sorted(shaking(group).items(), key=lambda kv: -kv[1][0]):
            if moving > 30 and turns > 0.05 * moving:
                print("  shaking: %s turned back in %d of %d moving frames" % (name, turns, moving))
    drops = sum(1 for a, b in zip(frames, frames[1:]) if b["lua"] < a["lua"] - 200)
    print("\nLua memory %.0f to %.0f KB, %d collections seen" % (min(f["lua"] for f in frames),
                                                                max(f["lua"] for f in frames), drops))


def trace(path, out):
    events, clock = [], 0.0
    for tid, name in ((1, "CPU"), (2, "GPU")):
        events.append({"ph": "M", "name": "thread_name", "pid": 1, "tid": tid, "args": {"name": name}})
    for f in read(path):
        events.append({"ph": "X", "name": "frame " + f["phase"], "pid": 1, "tid": 1, "ts": clock, "dur": f["total"] * 1000})
        for tid, kind in ((1, "cpu"), (2, "gpu")):
            for name, (start, ms) in f[kind].items():
                events.append({"ph": "X", "name": name, "pid": 1, "tid": tid, "ts": clock + start * 1000, "dur": ms * 1000})
        clock += f["total"] * 1000
    with open(out, "w") as o:
        json.dump({"traceEvents": events}, o)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out")
    parser.add_argument("--tag", default="perf")
    parser.add_argument("--scene", default="ch4_diamond")
    parser.add_argument("--window", default="0,0,3840,2054")
    parser.add_argument("--roam", type=int, default=20)
    parser.add_argument("--fight", type=int, default=35)
    parser.add_argument("--report")
    args = parser.parse_args()
    if args.report:
        return report(args.report)
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    log = os.path.join(out, args.tag + ".perf")
    seconds = 14 + args.roam + args.fight
    env = dict(os.environ, RTX_PERF=log, RTX_PERF_ROAM=str(args.roam), RTX_PERF_FIGHT=str(args.fight))
    subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                    os.path.join(ROOT, "tools", "testing", "run.ps1"), "-Tag", args.tag, "-OutDir", out,
                    "-Scene", "game/stealth/scenes/%s.scene.json" % args.scene, "-Window", args.window,
                    "-TestScript", "tools/testing/perf_driver.lua", "-Seconds", str(seconds),
                    "-Shots", "%d,%d" % (args.roam, seconds - 2)], cwd=ROOT, env=env)
    report(log)
    trace(log, os.path.join(out, args.tag + ".trace.json"))


if __name__ == "__main__":
    main()
