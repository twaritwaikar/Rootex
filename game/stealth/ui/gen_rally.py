"""Writes ui/rally.rml, the beat star (ui/img/rhythm_star.png, rhythm_flare.png) and the enemies' emblems
(ui/img/foe_*.png): the HUD of the rally combat (battle/rally_view.lua moves and fills it): the two lines
between the two cursors with the blows on them, the skills, the rally counter and what just happened. Colours and
font from palette.lua; the health bars are battle.rml's.

Positions are design pixels of a 1600 x 900 picture; rally_view.lua places and scales each group as a whole. Keep
LINES, MINE and FOE in step with it.

Run from anywhere: python game/stealth/ui/gen_rally.py (standard library only).
"""
import math
import os
import re

from build import FONT, HERE, P, hype_css
from gen_art import fill, png

BALLS = 28
LINKS = 8
SMASHES = 4
# as battle/foe_emblem.lua's SLOTS and PIECES
PLACES, PIECES = 8, 16
# the height of each line, by its number: 0 down, 3 up
LINES = {0: 814, 3: 730}
# where your cursor stands and the enemy's
MINE, FOE = 430, 1110
SKILLS = ("FIRE", "LIGHTNING", "WARD", "MEND", "DRAIN")
PIPS = 10

STYLE = """
        body { font-family: @font@; color: @text@; width: 100%; height: 100%; pointer-events: none; }
        div { display: block; position: absolute; }
        img { display: block; position: absolute; }
        img.glyph { display: inline-block; position: static; vertical-align: middle; }
        #lanes, #head { left: 0px; top: 0px; width: 0px; height: 0px; transform-origin: 0px 0px; }
        .line { left: 0px; width: 0px; height: 0px; }
        .strip { left: 372px; width: 788px; height: 44px; image-color: @base@d8; }
        .grain { left: 372px; width: 788px; height: 44px; image-color: #ece6da; }
        .wire { left: 430px; width: 680px; height: 2px; background-color: @sand@50; }
        /* the enemy's emblem, one to a line (battle/foe_emblem.lua moves it), and the pieces it places blows with:
           each one's middle is at the group's corner */
        .emblem, .place, .piece { left: 0px; top: 0px; width: 0px; height: 0px; transform-origin: 0px 0px; }
        .place, .piece { display: none; }
        .emback { left: -42px; top: -42px; width: 84px; height: 84px; image-color: @shade@; }
        .emface { left: -34px; top: -34px; width: 68px; height: 68px; image-color: @rose@; }
        .post { width: 192px; height: 40px; transform: rotate(90deg); }
        #myfill { left: 372px; width: 12px; height: 0px; background-color: @amber@; }
        #mytrack { left: 372px; top: 672px; width: 12px; height: 188px; background-color: @base@e8;
            border-width: 2px; border-color: @steel@; }
        #mycount { left: 322px; top: 638px; width: 156px; text-align: center; font-size: 26px;
            font-effect: outline(3px @shade@); }
        /* the beat star (battle/star.lua moves it), one to a line */
        .star, .flare { display: none; left: 0px; top: 0px; transform-origin: 50% 50%; }
        .star { width: 128px; height: 128px; }
        .starback { image-color: @shade@; }
        .flare { width: 192px; height: 192px; }
        /* a blow: its middle is at the group's corner */
        .ball { display: none; left: 0px; top: 0px; width: 0px; height: 0px; transform-origin: 0px 0px; }
        .trail { height: 22px; top: -11px; left: 0px; }
        .ring { left: -36px; top: -36px; width: 72px; height: 72px; }
        .edge { left: -27px; top: -27px; width: 54px; height: 54px; image-color: @shade@; }
        .face { left: -22px; top: -22px; width: 44px; height: 44px; }
        .sign { left: -20px; top: -20px; width: 40px; height: 40px; text-align: center; line-height: 40px; }
        .sign img.arrow { left: 6px; top: 6px; width: 28px; height: 28px; image-color: @base@; }
        .sign img.pad { left: 2px; top: 2px; width: 36px; height: 36px; }
        .who { left: -80px; top: -54px; width: 160px; text-align: center; font-size: 22px;
            font-effect: outline(3px @shade@); }
        .count { left: 20px; top: -38px; width: 60px; font-size: 24px; font-effect: outline(3px @shade@); }
        .link { display: none; left: 0px; top: 0px; width: 10px; background-color: @text@; }
        #phase { left: 360px; top: 866px; width: 600px; text-align: center; font-size: 32px;
            font-effect: outline(4px @shade@); }
        #log { left: 360px; top: 902px; width: 600px; text-align: center; font-size: 22px;
            font-effect: outline(3px @shade@); }
        #grade { display: none; left: 330px; top: 640px; width: 200px; text-align: center; font-size: 36px;
            font-effect: outline(4px @shade@); }
        #ward { display: none; left: 478px; top: 638px; width: 140px; text-align: left; font-size: 24px;
            color: @text@; font-effect: outline(3px @shade@); }
        /* where a faster one smashed a blow: its middle is at the group's corner */
        .smash { display: none; left: 0px; top: 0px; width: 0px; height: 0px; transform-origin: 0px 0px; }
        .mflare { left: -64px; top: -64px; width: 128px; height: 128px; }
        .mring { left: -40px; top: -40px; width: 80px; height: 80px; }
        /* the rally counter, at the top's middle */
        #rally { display: none; left: 0px; top: 0px; width: 0px; height: 0px; transform-origin: 0px 0px; }
        #rallyword { left: -200px; top: -34px; width: 400px; text-align: center; font-size: 60px;
            font-effect: outline(5px @shade@); }
        .rallychain { top: -20px; height: 40px; image-color: @sand@; }
        /* the skills, a compact stack just left of your cursor, on the lanes' own level */
        .skill { left: 164px; width: 190px; height: 34px; background-color: @base@e8; border-left-width: 8px;
            border-left-color: @steel@; }
        .skill.held { background-color: @raise@f8; border-left-color: @amber@; }
        .key { left: 0px; top: 3px; width: 50px; height: 26px; line-height: 26px; text-align: center;
            font-size: 18px; color: @dim@; }
        .skill.held .key { color: @text@; }
        .sname { left: 52px; top: -3px; width: 136px; font-size: 22px; color: @dim@; }
        .skill.held .sname { color: @text@; }
        .pip { top: 24px; width: 10px; height: 7px; background-color: @raise@; }
        .pip.on { background-color: @sand@; }
        .skill.held .pip.on { background-color: @amber@; }
        #gear { left: 164px; top: 622px; width: 200px; font-size: 17px; color: @dim@; }
"""


def img(name, ident="", cls="", style=""):
    return '<img%s%s src="img/%s.png"%s/>' % (
        ' id="%s"' % ident if ident else "", ' class="%s"' % cls if cls else "", name,
        ' style="%s"' % style if style else "")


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


# The enemies' emblems: a flat, sharp shape for each kind of enemy and each boss, in the family of your star.
# Two sets to choose from (battle/foe_emblem.lua picks): "a" curved like the star, "b" cut straight.
# In units of half the picture: x to the right, y down (the player is to the left)


def bend(a, control, b, steps=20):
    return [tuple((1 - t) ** 2 * a[i] + 2 * t * (1 - t) * control[i] + t * t * b[i] for i in (0, 1))
            for t in (k / steps for k in range(steps))]


def curved(*path):
    """A closed outline: tip, control, tip, control ... back to the first."""
    out = []
    for i in range(0, len(path), 2):
        out += bend(path[i], path[i + 1], path[(i + 2) % len(path)])
    return out


def star(points, turn, pinch):
    path = []
    for k in range(points):
        a = math.radians(turn + k * 360 / points)
        m = math.radians(turn + (k + 0.5) * 360 / points)
        path += [(math.cos(a), math.sin(a)), (pinch * math.cos(m), pinch * math.sin(m))]
    return curved(*path)


def ngon(points, turn, radius, dx=0.0, dy=0.0):
    return [(dx + radius * math.cos(math.radians(turn + k * 360 / points)),
             dy + radius * math.sin(math.radians(turn + k * 360 / points))) for k in range(points)]


def diamond(wide, tall, dx=0.0, dy=0.0):
    return [(dx, dy - tall), (dx + wide, dy), (dx, dy + tall), (dx - wide, dy)]


def arc(cx, r, start, stop, steps=40):
    return [(cx + r * math.cos(math.radians(start + (stop - start) * k / steps)),
             r * math.sin(math.radians(start + (stop - start) * k / steps))) for k in range(steps + 1)]


# each: (outline, 1 fills and 0 cuts), in order
FOES = {
    "a": {
        "apprentice": [(star(3, 180, 0.22), 1)],
        "caster": [(star(6, 90, 0.34), 1)],
        "warden": [(curved((-0.78, -0.86), (0.0, -0.55), (0.78, -0.86), (0.82, 0.25), (0.0, 1.0), (-0.82, 0.25)), 1)],
        "waking_ward": [(curved((-1.0, 0.0), (0.0, -1.15), (1.0, 0.0), (0.0, 1.15)), 1), (diamond(0.16, 0.5), 0)],
        # a crescent, its horns towards you
        "ysolde": [(arc(0.0, 0.94, -128, 128) + arc(-0.36, 0.78, 103, -103), 1)],
        "tamsin": [(curved((0.08, -1.0), (0.1, -0.45), (0.56, -0.08), (1.0, 0.4), (0.42, 0.82), (0.16, 1.04),
                           (-0.22, 0.94), (-0.92, 0.66), (-0.62, -0.28), (-0.44, 0.18), (-0.24, 0.16),
                           (-0.52, -0.46)), 1)],
        "balthazar": [(diamond(0.72, 1.0), 1), (diamond(0.44, 0.66), 0), (diamond(0.2, 0.34), 1)],
    },
    "b": {
        "apprentice": [(ngon(3, 180, 1.0, 0.12), 1), (ngon(3, 180, 0.52, 0.12), 0)],
        "caster": [(ngon(6, 0, 0.98), 1), (ngon(6, 0, 0.68), 0), (ngon(6, 30, 0.34), 1)],
        "warden": [([(-0.76, -0.82), (0.76, -0.82), (0.76, 0.16), (0.0, 0.98), (-0.76, 0.16)], 1),
                   ([(-0.08, -0.56), (0.08, -0.56), (0.08, 0.56), (-0.08, 0.56)], 0)],
        "waking_ward": [(ngon(4, 45, 1.04), 1), (ngon(4, 45, 0.74), 0), (diamond(0.44, 0.44), 1)],
        "ysolde": [([(-0.7, -0.94), (0.7, -0.94), (0.08, 0.0), (0.7, 0.94), (-0.7, 0.94), (-0.08, 0.0)], 1)],
        "tamsin": [([(-0.9, 0.0), (-0.06, -0.9), (0.24, -0.9), (-0.42, 0.0), (0.24, 0.9), (-0.06, 0.9)], 1),
                   ([(-0.12, 0.0), (0.64, -0.82), (0.94, -0.82), (0.36, 0.0), (0.94, 0.82), (0.64, 0.82)], 1)],
        "balthazar": [(diamond(0.74, 1.0), 1), ([(-1.0, -0.05), (1.0, -0.05), (1.0, 0.05), (-1.0, 0.05)], 0),
                      ([(-0.05, -1.0), (0.05, -1.0), (0.05, 1.0), (-0.05, 1.0)], 0)],
    },
}


def foe(name, size, layers):
    alpha = [0.0] * (size * size)
    half = size / 2
    for outline, value in layers:
        fill(alpha, size, size, [(half + x * (half - 1), half + y * (half - 1)) for x, y in outline], value)
    png(name, size, size, alpha)


def main():
    for kinds, emblems in FOES.items():
        for enemy, layers in emblems.items():
            foe("foe_%s_%s" % (kinds, enemy), 128, layers)
    astroid("rhythm_star", 128, 0.45)
    astroid("rhythm_flare", 192, 0.38, spurs=0.55)
    body = ['    <div id="lanes">']
    # an iron chain stands behind each cursor
    for x, name in ((MINE, "post0"), (FOE, "post1")):
        body.append('        %s' % img("chain_iron", name, "post", "left: %dpx; top: 746px;" % (x - 96)))
    for line, y in LINES.items():
        body.append('        <div class="line" id="line%d">' % line)
        body.append('            %s' % img("shard", cls="strip", style="top: %dpx;" % (y - 22)))
        body.append('            %s' % img("shard_tex", cls="grain", style="top: %dpx;" % (y - 22)))
        body.append('            <div class="wire" style="top: %dpx;"></div>' % (y - 1))
        # (its pictures are the enemy's: battle/foe_emblem.lua puts them in)
        body.append('            <div class="emblem" id="em%d"></div>' % line)
        body.append('        </div>')
    for i in range(1, PLACES + 1):
        body.append('        <div class="place" id="pl%d">%s</div>' % (
            i, "".join('<div class="piece" id="pl%d_%d"></div>' % (i, k) for k in range(1, PIECES + 1))))
    body.append('        <div id="mytrack"></div><div id="myfill"></div><div id="mycount"></div>')
    for line in LINES:
        body.append('        %s' % img("rhythm_star", "starback%d" % line, "star starback"))
        body.append('        %s' % img("rhythm_star", "star%d" % line, "star"))
        body.append('        %s' % img("rhythm_flare", "flare%d" % line, "flare"))
    for i in range(1, LINKS + 1):
        body.append('        <div class="link" id="k%d"></div>' % i)
    for i in range(1, BALLS + 1):
        body.append('        <div class="ball" id="b%d">%s%s%s%s<div class="sign" id="g%d"></div>'
                    '<div class="who" id="w%d"></div><div class="count" id="c%d"></div></div>' % (
                        i, img("glow", "t%d" % i, "trail"), img("ring_fat", "r%d" % i, "ring"),
                        img("diamond", "e%d" % i, "edge"), img("diamond", "f%d" % i, "face"), i, i, i))
    for i in range(1, SMASHES + 1):
        body.append('        <div class="smash" id="m%d">%s%s</div>' % (
            i, img("rhythm_flare", "mf%d" % i, "mflare"), img("ring_fat", "mr%d" % i, "mring")))
    body.append('        <div id="ward"></div><div id="grade"></div><div id="phase"></div><div id="log"></div>')
    for i, name in enumerate(SKILLS, 1):
        pips = "".join('<div class="pip" id="p%d_%d" style="left: %dpx;"></div>' % (i, k, 54 + (k - 1) * 13)
                       for k in range(1, PIPS + 1))
        body.append('        <div class="skill" id="s%d" style="top: %dpx;"><div class="key" id="key%d"></div>'
                    '<div class="sname">%s</div>%s</div>' % (i, 676 + (i - 1) * 36, i, name, pips))
    body.append('        <div id="gear"></div>')
    body.append("    </div>")
    body.append('    <div id="head">')
    body.append('        <div id="rally">%s%s<div id="rallyword"></div></div>' % (
        img("chain_iron", "chainl", "rallychain"), img("chain_iron", "chainr", "rallychain")))
    body.append("    </div>")
    page = """<rml>
<head>
    <title>Rally combat</title>
    <!-- written by gen_rally.py -->
    <style>%s    </style>
</head>
<body id="rally-page">
%s
</body>
</rml>
""" % (STYLE, "\n".join(body))
    with open(os.path.join(HERE, "rally.rml"), "w", encoding="utf-8", newline="\n") as f:
        # the palette's colours and font; the sizes are design pixels as written
        page = re.sub(r"@(\w+)@", lambda m: dict(P, font=FONT)[m.group(1)], page)
        # and the same rules again in the colours of each of the hype meter's levels
        style = page[page.index("<style>") + 7:page.index("    </style>")]
        f.write(page.replace("    </style>", hype_css(style, "rally-page") + "    </style>"))


if __name__ == "__main__":
    main()
