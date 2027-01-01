"""Builds the beat map maker and the fight demo as single HTML pages you open in Edge or Chrome.

The pages carry the music inside them, so they are written outside the repository. Never commit them.
See README.md for the setup. Needs numpy and ffmpeg.
"""
import argparse
import base64
import json
import re
import subprocess
import wave
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
# track name -> Demucs htdemucs_6s part
PARTS = {'drums': 'drums', 'bass': 'bass', 'guitar': 'guitar', 'synth': 'other', 'piano': 'piano', 'choir': 'vocals'}


def read(path):
    """A stereo 16 bit wav as floats in -1..1, and its sample rate."""
    with wave.open(str(path)) as f:
        x = np.frombuffer(f.readframes(f.getnframes()), np.int16).reshape(-1, 2).astype(np.float32) / 32768
        return x, f.getframerate()


def ogg(path):
    """Any audio file as base64 ogg, to put inside a page."""
    out = subprocess.run(['ffmpeg', '-v', 'error', '-i', str(path), '-c:a', 'libvorbis', '-q:a', '3', '-f', 'ogg', '-'],
                         capture_output=True, check=True).stdout
    return base64.b64encode(out).decode()


def half_beats(beatmaps, song):
    """Half-beat times from the first downbeat, following the detected beats where the tempo drifts."""
    lua = beatmaps.read_text()
    body = lua[lua.index('["game/assets/music/%s.wav"]' % song):]
    beats = [float(v) for v in re.findall(r'[\d.]+', re.search(r'beats = \{(.*?)\}', body, re.S)[1])]
    first = (int(re.search(r'downbeat = (\d+)', body)[1]) - 1) % 4
    return np.interp(np.arange(first, len(beats) - 1, 0.5), np.arange(len(beats)), beats)


def level(x, hop):
    """Loudness over half a second, at 200 steps a second."""
    e = (x[:len(x) // hop * hop].reshape(-1, hop) ** 2).mean(1)
    return np.sqrt(np.convolve(e, np.ones(100) / 100, 'same'))


def envelope(x, hop, smooth):
    e = (x[:len(x) // hop * hop].reshape(-1, hop) ** 2).mean(1)
    return np.sqrt(np.convolve(e, np.ones(smooth) / smooth, 'same'))


def drum_notes(x, sr):
    """Every kick (bottom lane) and snare or tom (top lane). Cymbal wash is left out."""
    hop, n = sr // 200, 1024
    frames = np.lib.stride_tricks.sliding_window_view(np.pad(x, (n // 2, n // 2)), n)[::hop]
    mag = np.abs(np.fft.rfft(frames * np.hanning(n), axis=1))
    f = np.fft.rfftfreq(n, 1 / sr)
    hits = []  # (time, lane, strength)
    for lane, lo, hi, least in ((1, 30, 150, 0.37), (0, 180, 2500, 0.35)):
        band = mag[:, (f >= lo) & (f < hi)]
        loudness = np.sqrt((band ** 2).sum(1))
        loud = np.percentile(loudness, 98) + 1e-9
        logm = np.log1p(40 * band / (band.max() + 1e-9))
        flux = np.maximum(logm - np.roll(logm, 3, axis=0), 0).mean(1)
        flux /= np.percentile(flux, 99) + 1e-9
        for i in range(20, len(flux) - 20):
            if flux[i] < flux[i - 9:i + 10].max() or flux[i] < np.median(flux[max(0, i - 40):i + 40]) + least:
                continue
            peak = loudness[i:i + 10].max()
            # a real hit is loud for this drum and jumps well above what was already ringing
            if peak < 0.25 * loud or peak < 1.6 * loudness[i - 8:i - 2].min():
                continue
            hits.append((i / 200, lane, float(flux[i] * min(1, peak / loud))))
    notes, last = [], None
    for t, lane, strength in sorted(hits):
        if last and t - last[0] < 0.07:  # the same stroke heard in both bands: keep the stronger
            if strength > last[2]:
                notes[-1]['lane'] = lane
                last = (last[0], lane, strength)
            continue
        notes.append({'t': round(t, 3), 'lane': lane, 'hold': 0})
        last = (t, lane, strength)
    return notes


def fill_notes(parts, sr, grid):
    """The starter notes for each instrument, behind the "Fill" buttons."""
    beat = float(np.median(np.diff(grid))) * 2
    hop = sr // 200
    mono = {name: x.mean(1) for name, x in parts.items()}
    whole = level(sum(mono.values()), hop)
    out = [{'name': 'Drums', 'notes': drum_notes(mono['drums'], sr)}]
    for name, gap, thresh in (('bass', 0.25, 0.15), ('guitar', 0.2, 0.15), ('synth', 0.25, 0.15),
                              ('piano', 0.25, 0.15), ('choir', 0.3, 0.12)):
        x = mono[name]
        env = envelope(x, hop, 3)
        loud = np.percentile(env, 95) + 1e-9
        rise = np.maximum(env - np.roll(env, 6), 0) / loud
        body = level(x, hop)
        # only count a part where it is really playing: near its own normal level, and audible within the song
        gate = -25 if name == 'choir' else max(20 * np.log10(np.percentile(body, 95) + 1e-9) - 10, -38)
        notes = []
        for i in range(12, len(env) - 24):
            if not (rise[i] > thresh and rise[i] == rise[i - 12:i + 13].max() and env[i:i + 16].max() > 0.25 * loud):
                continue
            t = i / 200 - 0.02
            if notes and t - notes[-1]['t'] < gap:
                continue
            m = min(i + 40, len(body) - 1)
            if 20 * np.log10(body[m] + 1e-9) < gate or body[m] < 0.1 * whole[m]:
                continue
            j, peak = i + 10, env[i:i + 16].max()
            while j < len(env) - 1 and env[j] > 0.55 * peak:
                j += 1
            held = (j - i) / 200
            lane = 1 - int(np.abs(grid - t).argmin()) % 2
            notes.append({'t': round(max(0, t), 3), 'lane': lane,
                          'hold': round(min(held, 2 * beat), 3) if held > 1.3 * beat else 0})
        out.append({'name': name.capitalize(), 'notes': notes})
    return out


def starter_chart(parts, sr, grid):
    """The fight demo's own notes, used until a saved beat map is opened: per bar, [half-beat, hold]."""
    bars = (len(grid) - 1) // 8
    charts = {}
    for name in ('bass', 'guitar', 'synth', 'choir', 'drums', 'piano'):
        env = envelope(parts[name].mean(1), sr // 200, 4)
        loud = np.percentile(env, 90)
        rise = np.maximum(env - np.roll(env, 6), 0)
        cells = []  # per half-beat: (onset strength, seconds it keeps sounding)
        for k in range(len(grid) - 1):
            c = int(grid[k] * 200)
            s = rise[max(0, c - 12):c + 13].max() / (loud + 1e-9)
            on = env[c:c + 20].max()
            j = c + 8
            while j < len(env) - 1 and env[j] > 0.55 * on:
                j += 1
            cells.append((float(s) if on > 0.25 * loud else 0.0, (j - c) / 200))
        charts[name] = cells

    def bar_notes(name, bar):
        out, busy = [], -1
        for h in range(8):
            k = bar * 8 + h
            s, length = charts[name][k]
            if h <= busy or s <= 0.25:
                continue
            halves = int(length / (grid[k + 1] - grid[k]))
            hold = min(halves, 4, 7 - h) if name != 'drums' and halves >= 3 else 0
            out.append((h, hold, s))
            busy = h + hold
        for o in sorted(out, key=lambda o: o[2] + (0.3 if o[0] % 2 == 0 else 0))[:max(0, len(out) - 5)]:
            out.remove(o)
        for o in list(out):
            have = {p[0] for p in out}
            if o[0] - 1 in have and o[0] - 2 in have:
                out.remove(o)
        return out

    chart = []
    for block in range(0, bars, 4):  # every 4 bars follow whichever melody part has the most playable rhythm
        span = range(block, min(block + 4, bars))
        lead = min(('guitar', 'synth', 'choir', 'bass'),
                   key=lambda n: sum(abs(len(bar_notes(n, b)) - 4) for b in span))
        for b in span:
            chart.append([[h, hold] for h, hold, _ in bar_notes(lead, b)] or [[0, 0], [4, 0]])
    return chart


def page(template, out, **values):
    text = (HERE / template).read_text(encoding='utf-8')
    for key, value in values.items():
        text = text.replace('__%s__' % key, value)
    out.write_text(text, encoding='utf-8')
    print('wrote', out)


def main():
    documents = Path.home() / 'Documents' / 'TheRaid-stems'
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument('--songs', nargs='+', default=['boss', 'battle', 'boss_final'])
    p.add_argument('--stems', type=Path, default=documents / 'stems' / 'htdemucs_6s')
    p.add_argument('--out', type=Path, default=documents / 'pages')
    p.add_argument('--fight-song', default='boss', help='the song the fight demo plays')
    args = p.parse_args()
    if ROOT in args.out.resolve().parents or args.out.resolve() == ROOT:
        p.error('--out is inside the repository: the pages contain the music and must stay out of git')
    args.out.mkdir(parents=True, exist_ok=True)
    beatmaps = next((ROOT / 'game' / 'stealth').rglob('beatmaps.lua'))

    for song in args.songs:
        grid = half_beats(beatmaps, song)
        parts, sr = {}, 0
        for name, part in PARTS.items():
            parts[name], sr = read(args.stems / song / (part + '.wav'))
        stems = json.dumps({name: ogg(args.stems / song / (part + '.wav')) for name, part in PARTS.items()})
        times = [round(float(v), 3) for v in grid]
        page('mapper.html', args.out / ('beatmapper_%s.html' % song), SONG=song, STEMS=stems,
             FILL=json.dumps(fill_notes(parts, sr, grid), separators=(',', ':')),
             DATA=json.dumps({'grid': times, 'song': ogg(ROOT / 'game' / 'assets' / 'music' / (song + '.wav'))},
                             separators=(',', ':')))
        if song == args.fight_song:
            page('fight.html', args.out / 'fight.html', STEMS=stems,
                 DATA=json.dumps({'grid': times, 'bars': starter_chart(parts, sr, grid)}, separators=(',', ':')))


if __name__ == '__main__':
    main()
