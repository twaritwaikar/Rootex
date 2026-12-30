"""The sounds of the rhythm keys: A (kick), S (snare), D (cymbals), five takes of each, tuned to each combat
track. All synthesised here; standard library only, plus ffmpeg to cut the track snippets.

    python game/stealth/tools/gen_rhythm_sfx.py
        writes the takes and a picker page to game/assets/sfx_candidates/ (rhythm_keys.html; not in git)
    python game/stealth/tools/gen_rhythm_sfx.py --install "battle=2,3,1 boss=2,3,1 boss_final=2,3,1"
        writes the picked takes (A,S,D per track) to game/stealth/audio/key_<track>_<key>.wav, which the game
        plays on a hit note. Then run build_level.py, which gives the levels their voices.
"""
import base64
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
BEATMAPS = os.path.join(ROOT, "game/stealth/battle/beatmaps.lua")
SR = 44100
SNIPPET = 12.0  # seconds
TAU = 2 * math.pi

# The key of each combat track, measured from its audio (energy per semitone against the major and minor
# key profiles): kick = root of the track, snare = a note of its chord in the middle, cymbals = high.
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


# Building blocks ------------------------------------------------------------

def silence(seconds):
    return [0.0] * int(seconds * SR)


def mix(out, part, gain=1.0, at=0.0):
    start = int(at * SR)
    for i in range(min(len(part), len(out) - start)):
        out[start + i] += part[i] * gain


def osc(seconds, freq, decay, attack=0.001, shape=math.sin, phase=0.0):
    """freq: Hz, or a function of the time."""
    out = []
    for i in range(int(seconds * SR)):
        t = i / SR
        f = freq(t) if callable(freq) else freq
        phase += f / SR
        out.append(shape(TAU * phase) * math.exp(-t / decay) * min(1.0, t / attack))
    return out


def saw(x):
    return 2 * ((x / TAU) % 1.0) - 1


def fm(seconds, carrier, ratio, index, decay):
    out = []
    for i in range(int(seconds * SR)):
        t = i / SR
        mod = math.sin(TAU * carrier * ratio * t) * index * math.exp(-t / (decay * 0.6))
        out.append(math.sin(TAU * carrier * t + mod) * math.exp(-t / decay) * min(1.0, t / 0.001))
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


# The takes ------------------------------------------------------------------

def kick(n, root):
    f, out = hz(root), silence(0.42)
    click = biquad(noise(0.02, 0.003, 11), "high", 2500)
    if n == 1:  # punch
        mix(out, osc(0.4, drop(f, 4.5, 0.022), 0.11))
        mix(out, osc(0.15, f * 2, 0.05), 0.35)
        mix(out, click, 0.5)
        return "Punch", drive(out, 2.0)
    if n == 2:  # long sub with grit
        mix(out, osc(0.42, drop(f, 3.0, 0.03), 0.24))
        mix(out, click, 0.3)
        return "Deep boom", drive(out, 3.2)
    if n == 3:  # thump of skin and floor
        mix(out, osc(0.3, drop(f * 2, 2.0, 0.018), 0.07), 0.8)
        mix(out, osc(0.4, f, 0.12), 0.8)
        mix(out, biquad(noise(0.15, 0.03, 12), "low", 320), 2.2)
        return "Floor thump", drive(out, 1.7)
    if n == 4:  # tom which rings its note
        mix(out, osc(0.42, drop(f * 2, 1.6, 0.04), 0.16))
        mix(out, osc(0.3, f * 3, 0.08), 0.3)
        mix(out, osc(0.2, f * 4, 0.04), 0.25)
        mix(out, click, 0.35)
        return "War tom", drive(out, 1.5)
    mix(out, biquad(osc(0.36, f * 2, 0.11, shape=saw), "low", f * 14, 1.6), 0.8)  # bass hit
    mix(out, osc(0.4, drop(f, 3.5, 0.02), 0.13))
    mix(out, click, 0.4)
    return "Bass stab", drive(out, 2.4)


def snare(n, note):
    f, out = hz(note), silence(0.34)
    if n == 1:  # crack over a tuned body
        mix(out, osc(0.2, drop(f, 1.8, 0.012), 0.055), 0.9)
        mix(out, biquad(noise(0.3, 0.07, 21), "high", 1400), 0.7)
        mix(out, biquad(noise(0.05, 0.008, 22), "band", 3500, 1.0), 2.0)
        return "Crack", drive(out, 2.0)
    if n == 2:  # clap: three slaps and a tail
        for i, at in enumerate((0.0, 0.011, 0.023)):
            mix(out, biquad(noise(0.02, 0.006, 23 + i), "band", 1500, 1.2), 2.4, at)
        mix(out, biquad(noise(0.28, 0.07, 26), "band", 1300, 0.9), 1.8, 0.03)
        mix(out, osc(0.25, f * 2, 0.06), 0.45)
        return "Clap", drive(out, 1.6)
    if n == 3:  # rimshot on a block
        mix(out, osc(0.2, f * 2, 0.045), 0.8)
        mix(out, osc(0.2, f * 3, 0.03), 0.6)
        mix(out, osc(0.1, f * 6.02, 0.012), 0.5)
        mix(out, biquad(noise(0.03, 0.005, 27), "high", 2000), 1.0)
        return "Rimshot", drive(out, 1.8)
    if n == 4:  # the track's chord, struck
        for k, gain in ((0, 0.8), (7, 0.55), (12, 0.6), (19, 0.25)):
            mix(out, biquad(osc(0.32, hz(note + k), 0.09, shape=saw), "low", f * 9), gain * 0.55)
        mix(out, biquad(noise(0.2, 0.04, 28), "high", 1800), 0.55)
        return "Chord stab", drive(out, 1.5)
    crushed = biquad(noise(0.3, 0.06, 29), "band", 2200, 0.7)  # held samples: torn and dirty
    for i in range(len(crushed)):
        crushed[i] = crushed[i - i % 6]
    mix(out, crushed, 1.6)
    mix(out, osc(0.22, drop(f, 2.5, 0.02), 0.07), 0.9)
    return "Crunch", drive(out, 2.6)


def cymbal(n, note):
    f, out = hz(note), silence(0.45)
    hiss = lambda seconds, decay, seed, freq: biquad(biquad(noise(seconds, decay, seed), "high", freq), "high", freq)
    if n == 1:  # tight hat with a pitched tick
        mix(out, hiss(0.16, 0.028, 31, 7000), 0.9)
        mix(out, osc(0.14, f * 2, 0.03), 0.5)
        mix(out, osc(0.1, f * 3, 0.018), 0.25)
        return "Tight hat", drive(out, 1.4)
    if n == 2:  # small bell
        mix(out, fm(0.45, f, 3.5, 2.2, 0.12), 0.8)
        mix(out, osc(0.3, f * 2, 0.07), 0.25)
        mix(out, hiss(0.03, 0.006, 32, 6000), 0.6)
        return "Bell", out
    if n == 3:  # splash: metal partials on the chord under a wash
        for k in (0, 7, 12, 19, 24):
            mix(out, fm(0.45, hz(note + k), 1.414, 3.0, 0.1), 0.17)
        mix(out, hiss(0.45, 0.13, 33, 5000), 0.75)
        return "Splash", drive(out, 1.3)
    if n == 4:  # glass chime: root, fifth, octave in quick succession
        for i, k in enumerate((0, 7, 12)):
            mix(out, osc(0.38, hz(note + k), 0.1), 0.5, i * 0.012)
            mix(out, osc(0.2, hz(note + k) * 2.76, 0.03), 0.12, i * 0.012)
        mix(out, hiss(0.08, 0.02, 34, 8000), 0.4)
        return "Glass chime", out
    mix(out, biquad(noise(0.22, 0.06, 35, attack=0.004), "band", 6000, 1.4), 1.6)  # blade
    mix(out, osc(0.3, drop(f * 2, 0.8, 0.03), 0.09), 0.45)
    mix(out, osc(0.3, drop(f * 3, 0.8, 0.03), 0.07), 0.3)
    return "Blade zing", drive(out, 1.5)


MAKERS = {"A": (kick, "kick"), "S": (snare, "snare"), "D": (cymbal, "cym")}
# Loudness (RMS of the first 150 ms) which every take of a key is brought to, and the loudest peak allowed
LOUDNESS = {"A": 0.30, "S": 0.20, "D": 0.14}
PEAK = 0.92


def take(track, key, n):
    """(name of the take, its samples), level matched and ending at nothing."""
    make, which = MAKERS[key]
    name, x = make(n, TRACKS[track][which])
    head = x[:int(0.15 * SR)]
    rms = math.sqrt(sum(v * v for v in head) / len(head))
    gain = min(LOUDNESS[key] / rms, PEAK / max(abs(v) for v in x))
    fade = int(0.03 * SR)
    return name, [v * gain * min(1.0, (len(x) - i) / fade) for i, v in enumerate(x)]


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
    for track, info in TRACKS.items():
        start, music, hits = snippet(track)
        entry = {"id": track, "title": "%s: %s.wav" % (info["title"], track), "key": info["key"],
                 "start": round(start, 1), "music": uri(music),
                 "hits": [[round(t, 3), b] for t, b in hits], "keys": []}
        for key, _, band, drum in KEYS:
            takes = []
            for n in range(1, 6):
                name, x = take(track, key, n)
                wav = wav_bytes(x)
                save(os.path.join(OUT, "rhythm_keys", track, "%s_%d.wav" % (key, n)), wav)
                takes.append({"n": n, "name": name, "data": uri(wav)})
            entry["keys"].append({"key": key, "band": band, "drum": drum,
                                  "note": note_name(info[MAKERS[key][1]]), "takes": takes})
        data.append(entry)
        print("%s: snippet at %.1f s, %d hits" % (track, start, len(hits)))
    page = PAGE.replace("/*DATA*/", json.dumps(data))
    save(os.path.join(OUT, "rhythm_keys.html"), page.encode("utf-8"))
    print(os.path.join(OUT, "rhythm_keys.html"))


PAGE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Sound picker: rhythm keys</title>
<style>
:root{--bg:#121114;--card:#1c1b20;--line:#34323b;--text:#e6e2da;--dim:#9a958c;--amber:#ffb02e}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:15px/1.45 system-ui,sans-serif}
main{max-width:900px;margin:0 auto;padding:16px 16px 140px}h1{font-size:22px}h2{color:var(--amber);border-bottom:1px solid var(--line);margin-top:36px}
.ev{background:var(--card);border:1px solid var(--line);border-radius:6px;padding:12px;margin:12px 0}.ev.done{border-color:var(--amber)}
.ev h3{margin:0;font-size:16px}.when,.meta{color:var(--dim);font-size:13px}
.row{display:flex;gap:10px;align-items:center;flex-wrap:wrap;border-top:1px solid var(--line);padding:6px 0}
.row label{min-width:190px;cursor:pointer}
button{background:#2a2830;color:var(--text);border:1px solid var(--line);border-radius:4px;padding:5px 10px;cursor:pointer}
footer{position:fixed;left:0;right:0;bottom:0;background:#0d0c0fee;border-top:1px solid var(--line);padding:10px 16px;display:flex;gap:14px;align-items:center;flex-wrap:wrap}
footer .go{background:var(--amber);color:#121114;border:0;font-weight:700}
#out{display:none;width:100%;height:70px;background:#0d0c0f;color:var(--text)}
</style></head><body><main>
<h1>Pick the key sounds</h1>
<p>A = kick, S = snare, D = cymbals. Five synthesised takes of each, tuned to each combat track. Pick one per key per
track. <b>&#9654; alone</b> plays it once; <b>&#9654; on the track</b> plays 12 s of the music with it on every hit of
its drum, and the other two keys with your picks. You can also press A, S, D yourself while anything plays: they sound
your picks for the track last played. Choices are saved in this browser; end with <b>Copy my picks</b>.</p>
<div id="list"></div></main>
<footer><button class="go" id="copy">Copy my picks</button><button id="stop">Stop</button>
<label>Music <input type="range" id="music" min="0" max="1" step="0.05" value="0.45"></label>
<label>Keys <input type="range" id="keys" min="0" max="1" step="0.05" value="0.85"></label>
<span id="count"></span><textarea id="out" readonly></textarea></footer>
<script>
const DATA=/*DATA*/, KEY="stealth-rhythm-key-picks";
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
const picked=(track,key)=>st[track.id+" "+key.key];
async function onTrack(track,key,n){stopAll();current=track;audio();
  const sounds=track.keys.map(k=>{const pick=k===key?n:picked(track,k);return pick?k.takes[pick-1].data:null});
  await Promise.all([track.music,...sounds.filter(Boolean)].map(load));stopAll();
  const t=ctx.currentTime+0.1;play(track.music,musicGain,t);
  for(const [at,band] of track.hits){const i=track.keys.findIndex(k=>k.band===band);if(sounds[i])play(sounds[i],keyGain,t+at)}}
function refresh(){let done=0,all=0;for(const t of DATA)for(const k of t.keys){all++;const p=picked(t,k);if(p)done++;
  const box=document.getElementById(t.id+k.key);box.classList.toggle("done",!!p);
  for(const i of box.querySelectorAll("input"))i.checked=+i.value===p}
  count.textContent=done+" of "+all+" picked"}
function save(){try{localStorage.setItem(KEY,JSON.stringify(st))}catch(e){}refresh()}
for(const track of DATA){
  list.append(el("h2",{},track.title),el("div",{className:"when"},"Key: "+track.key+". Snippet from "+track.start+" s."),
    el("button",{onclick:()=>onTrack(track)},"\\u25B6 the track with my picks"));
  for(const key of track.keys){
    const box=el("section",{className:"ev",id:track.id+key.key},el("h3",{},key.key+"  "+key.drum+"  (tuned to "+key.note+")"));
    for(const take of key.takes){
      const radio=el("input",{type:"radio",name:track.id+key.key,value:take.n});
      radio.onchange=()=>{st[track.id+" "+key.key]=take.n;save()};
      box.append(el("div",{className:"row"},el("label",{},radio," #"+take.n+" "+take.name),
        el("button",{onclick:()=>{current=track;audio();play(take.data,keyGain,0)}},"\\u25B6 alone"),
        el("button",{onclick:()=>onTrack(track,key,take.n)},"\\u25B6 on the track"),
        el("button",{onclick:()=>{for(const t of DATA)st[t.id+" "+key.key]=take.n;save()}},"use #"+take.n+" for every track")))}
    list.append(box)}
}
document.addEventListener("keydown",e=>{const k=current.keys.find(k=>k.key===e.key.toUpperCase());
  if(k&&!e.repeat&&!e.ctrlKey&&!e.metaKey&&picked(current,k)){audio();play(k.takes[picked(current,k)-1].data,keyGain,0)}});
music.oninput=keys.oninput=volumes;stop.onclick=stopAll;
copy.onclick=async()=>{const t="Rhythm key picks (A,S,D): "+DATA.map(tr=>tr.id+"="+tr.keys.map(k=>picked(tr,k)||"?").join(",")).join(" ");
  out.value=t;out.style.display="block";out.select();
  let ok=false;try{await navigator.clipboard.writeText(t);ok=true}catch(e){try{ok=document.execCommand("copy")}catch(_){}}
  copy.textContent=ok?"Copied":"Select the text and copy";setTimeout(()=>copy.textContent="Copy my picks",2000)};
refresh();
</script></body></html>
"""


def install(picks):
    for part in picks.split():
        track, numbers = part.split("=")
        for (key, name, _, _), n in zip(KEYS, numbers.split(",")):
            path = os.path.join(AUDIO, "key_%s_%s.wav" % (track, name))
            save(path, wav_bytes(take(track, key, int(n))[1]))
            print(path)
    print("Now run game/stealth/tools/build_level.py, so that the levels get the voices.")


def main():
    if len(sys.argv) > 2 and sys.argv[1] == "--install":
        install(sys.argv[2])
    else:
        picker()


if __name__ == "__main__":
    main()
