"""Writes ui/rhythm.rml and ui/img/rhythm_*.png: the beat star and the key lane of rhythm combat
(battle/rhythm_ui.lua places and turns them). Colours and font from palette.lua; battle.rml loads the font.

Run from anywhere: python game/stealth/ui/gen_rhythm.py (standard library only).
"""
import os
import random

from build import FONT, FONT_SCALE, HERE, P, hype_css
from gen_art import png

NOTES, TICKS, SLOTS = 20, 6, 14
BURSTS, SHARDS = 6, 8  # keys bursting as they are hit (battle/rhythm_ui.lua)


def astroid(name, size, power, spurs=0.0):
    """A four pointed star with long points and a slim middle; spurs: shorter points between them."""
    half, sub = size / 2, 4
    alpha = []
    for y in range(size):
        for x in range(size):
            inside = 0
            for j in range(sub):
                for i in range(sub):
                    u = (x + (i + 0.5) / sub - half) / half
                    v = (y + (j + 0.5) / sub - half) / half
                    hit = abs(u) ** power + abs(v) ** power <= 1
                    if not hit and spurs:
                        a, b = (u + v) * 0.7071 / spurs, (u - v) * 0.7071 / spurs
                        hit = abs(a) ** power + abs(b) ** power <= 1
                    inside += hit
            alpha.append(inside / (sub * sub))
    png(name, size, size, alpha)


def diamond(name, size, inner):
    half = size / 2
    alpha = []
    for y in range(size):
        for x in range(size):
            d = (abs(x + 0.5 - half) + abs(y + 0.5 - half)) / half
            edge = max(0.0, min(1.0, (1.0 - d) * half))
            alpha.append(edge * max(0.0, min(1.0, (d - inner) * half)) if inner else edge)
    png(name, size, size, alpha)


def beam(name, width, height):
    """A strike of light: white hot down the middle, gone at both ends."""
    alpha = []
    for y in range(height):
        v = abs((y + 0.5) / height * 2 - 1)
        for x in range(width):
            u = abs((x + 0.5) / width * 2 - 1)
            alpha.append(min(1.0, (1 - u) ** 3 + 0.35 * (1 - u)) * (1 - v * v))
    png(name, width, height, alpha)


def across(name, width, height):
    """The same strike lying down, for the lane."""
    alpha = []
    for y in range(height):
        v = abs((y + 0.5) / height * 2 - 1)
        for x in range(width):
            u = abs((x + 0.5) / width * 2 - 1)
            alpha.append(min(1.0, (1 - v) ** 3 + 0.35 * (1 - v)) * (1 - u ** 4))
    png(name, width, height, alpha)


def edge(name, width, height):
    """Light from the side of the picture, torn into streaks as scraped iron would."""
    rng = random.Random(7)
    reach = []
    while len(reach) < height:
        r, run = rng.uniform(0.6, 1.0), rng.randint(2, 11)
        reach += [r] * run
    alpha = []
    for y in range(height):
        v = abs((y + 0.5) / height * 2 - 1)
        for x in range(width):
            u = (x + 0.5) / width / reach[y]
            alpha.append(max(0.0, 1 - u) ** 2 * (1 - 0.5 * v ** 4))
    png(name, width, height, alpha)


def rml():
    font = lambda n: round(n * FONT_SCALE)
    ticks = "".join('<div class="tick" id="rt%d"></div>' % i for i in range(1, TICKS + 1))
    notes = "".join(
        '<div class="note" id="rn%d"><img class="back" id="rb%d" src="img/rhythm_note.png"/>'
        '<img class="face" id="rf%d" src="img/rhythm_note.png"/><div class="key" id="rk%d"></div></div>' % (i, i, i, i)
        for i in range(1, NOTES + 1))
    slots = "".join(
        '<div class="note" id="pn%d"><img class="back" id="pb%d" src="img/rhythm_note.png"/>'
        '<img class="face" id="pf%d" src="img/rhythm_note.png"/><div class="key" id="pk%d"></div></div>' % (i, i, i, i)
        for i in range(1, SLOTS + 1))
    bursts = "".join(
        '<img class="beam" id="bb%d" src="img/rhythm_beam.png"/>'
        '<img class="boom" id="be%d" src="img/rhythm_flare.png"/><img class="ring" id="bg%d" src="img/rhythm_socket.png"/>'
        '<img class="ring" id="br%d" src="img/rhythm_socket.png"/>'
        % (i, i, i, i)
        + "".join('<img class="shard" id="bs%d_%d" src="img/rhythm_note.png"/>' % (i, j) for j in range(1, SHARDS + 1))
        + '<img class="core" id="bc%d" src="img/rhythm_star.png"/>' % i for i in range(1, BURSTS + 1))
    css = """
        body { font-family: %(font)s; color: %(text)s; width: 100%%; height: 100%%; pointer-events: none; }
        div { display: block; position: absolute; }
        img { display: block; position: absolute; }
        img.glyph { display: inline-block; position: static; vertical-align: middle; }
        #lane, .tick { display: none; left: 0px; top: 0px; background-color: %(sand)s90; transform-origin: 0px 0px; }
        .tick { width: 3px; height: 22px; }
        #lglow { display: none; left: 0px; top: 0px; background-color: %(sand)s; transform-origin: 0px 0px; }
        .note { display: none; left: 0px; top: 0px; width: 0px; height: 0px; }
        .note .back { left: -40px; top: -40px; width: 80px; height: 80px; image-color: %(shade)s; }
        .note .face { left: -34px; top: -34px; width: 68px; height: 68px; image-color: %(steel)s; }
        .note .key { left: -60px; top: -%(half)dpx; width: 120px; text-align: center; font-size: %(key)dpx;
            font-effect: outline(3px %(shade)s); }
        #star, #starback, #flare { display: none; left: 0px; top: 0px; transform-origin: 50%% 50%%; }
        #star, #starback { width: 128px; height: 128px; }
        #starback { image-color: %(shade)s; }
        #flare { width: 192px; height: 192px; }
        .beam { display: none; left: 0px; top: 0px; width: 64px; height: 512px; transform-origin: 50%% 50%%; }
        #lflash { display: none; left: 0px; top: 0px; transform-origin: 0px 0px; }
        #edgel, #edger, #snarel, #snarer { display: none; left: 0px; top: 0px; transform-origin: 50%% 50%%; }
        .boom, .ring, .shard, .core { display: none; left: 0px; top: 0px; transform-origin: 50%% 50%%; }
        .boom { width: 192px; height: 192px; }
        .ring, .shard { width: 80px; height: 80px; }
        .core { width: 128px; height: 128px; image-color: #ffffff; }
        #drumwait { display: none; left: 0px; top: 0px; width: 400px; text-align: center; font-size: %(wait)dpx;
            font-effect: outline(3px %(shade)s); transform-origin: 50%% 50%%; }
        #grade { display: none; left: 0px; top: 0px; width: 300px; text-align: center; font-size: %(grade)dpx;
            font-effect: outline(4px %(shade)s); transform-origin: 50%% 50%%; }
""" % dict(P, font=FONT, key=font(42), half=font(42) // 2 + 2, grade=font(44), wait=font(24))
    css += hype_css(css, "rhythm")
    return """<rml>
<head>
    <title>Rhythm</title>
    <style>%s    </style>
</head>
<body id="rhythm">
    <img id="edgel" src="img/rhythm_edge.png"/><img id="edger" src="img/rhythm_edge.png"/>
    <img id="snarel" src="img/rhythm_edge.png"/><img id="snarer" src="img/rhythm_edge.png"/>
    <img id="lflash" src="img/rhythm_beam_h.png"/>
    <div id="lglow"></div>
    <div id="lane"></div>%s
    <img id="starback" src="img/rhythm_star.png"/>
    <img id="star" src="img/rhythm_star.png"/>
    <img id="flare" src="img/rhythm_flare.png"/>
    %s
    %s
    %s
    <div id="grade"></div>
    <div id="drumwait">Waiting for the drums</div>
</body>
</rml>
""" % (css, ticks, bursts, notes, slots)


def main():
    astroid("rhythm_star", 128, 0.45)
    astroid("rhythm_flare", 192, 0.38, spurs=0.55)
    diamond("rhythm_note", 80, 0)
    diamond("rhythm_socket", 80, 0.72)  # the ring of a burst
    beam("rhythm_beam", 64, 512)
    across("rhythm_beam_h", 512, 32)
    edge("rhythm_edge", 128, 512)
    with open(os.path.join(HERE, "rhythm.rml"), "w", encoding="utf-8", newline="\n") as f:
        f.write(rml())


if __name__ == "__main__":
    main()
