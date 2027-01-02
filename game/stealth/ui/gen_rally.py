"""Writes ui/rally.rml, the beat star (ui/img/rhythm_star.png, rhythm_flare.png), the enemy's emblem
(ui/img/foe_sigil.png) and the skills' ties (ui/img/skill_tie.png): the HUD of the rally combat (battle/rally_view.lua moves and fills it): the two lines
between the two cursors with the blows on them, the skills fanned out of the fighter, the rally counter and, at the top, what just happened. Colours and
font from palette.lua; the health bars are battle.rml's.

Positions are design pixels of a 1600 x 900 picture; rally_view.lua places and scales each group as a whole. Keep
LINES, MINE and FOE in step with it.

Run from anywhere: python game/stealth/ui/gen_rally.py (standard library only).
"""
import math
import os
import random
import re
import sys

from build import FONT, HERE, P, hype_css
from gen_art import png
# (tools/ is beside ui/)
sys.path.append(os.path.join(HERE, "..", "tools"))
from gen_opening_art import value_noise

BALLS = 28
LINKS = 8
SMASHES = 4
# as battle/foe_emblem.lua's SLOTS and PIECES
PLACES, PIECES = 8, 16
# the height of each line, by its number: 0 down, 3 up
LINES = {0: 814, 3: 730}
# where your cursor stands and the enemy's
MINE, FOE = 270, 1190
SKILLS = ("FIRE", "LIGHTNING", "WARD", "MEND", "DRAIN")
PIPS = 10
# rally_data.lua's skills' need
NEEDS = (5, 10, 3, 4, 4)
# a skill's plate, a slim parallelogram: its width, height, how far its top leans past its bottom, and the gap
# between the bars which fill it
WIDE, TALL, LEAN, GAP = 260, 30, 9.0, 3.0
# rally_data.lua's skills' desc
DESCS = ("30 damage", "70 damage", "stops 3 blows", "heal 50", "15 damage, heal 20")

STYLE = """
        body { font-family: @font@; color: @text@; width: 100%; height: 100%; pointer-events: none; }
        div { display: block; position: absolute; }
        img { display: block; position: absolute; }
        img.glyph { display: inline-block; position: static; vertical-align: middle; }
        #lanes, #head { left: 0px; top: 0px; width: 0px; height: 0px; transform-origin: 0px 0px; }
        .line { left: 0px; width: 0px; height: 0px; }
        .strip { left: 212px; width: 1028px; height: 44px; image-color: @base@d8; }
        .grain { left: 212px; width: 1028px; height: 44px; image-color: #ece6da; }
        .wire { left: 270px; width: 920px; height: 2px; background-color: @sand@50; }
        /* the enemy's emblem, one to a line (battle/foe_emblem.lua moves it), and the pieces it places blows with:
           each one's middle is at the group's corner */
        .emblem, .place, .piece { left: 0px; top: 0px; width: 0px; height: 0px; transform-origin: 0px 0px; }
        .place, .piece { display: none; }
        .emback { left: -42px; top: -42px; width: 84px; height: 84px; image-color: @shade@; }
        .emface { left: -34px; top: -34px; width: 68px; height: 68px; image-color: @steel@; }
        .emrim { left: -26px; top: -26px; width: 52px; height: 52px; image-color: @dim@; }
        .emheart { left: -14px; top: -14px; width: 28px; height: 28px; image-color: @rose@; }
        .post { width: 192px; height: 40px; transform: rotate(90deg); }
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
        /* what just happened, at the top middle of the screen (the group stands there) */
        #log { left: -420px; top: -104px; width: 840px; text-align: center; font-size: 18px; color: @sand@;
            font-effect: outline(2px @shade@); }
        #grade { display: none; left: 170px; top: 640px; width: 200px; text-align: center; font-size: 36px;
            font-effect: outline(4px @shade@); }
        #ward { display: none; left: 318px; top: 638px; width: 140px; text-align: left; font-size: 24px;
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
        /* the skills fanned out of the fighter (battle/skill_fan.lua), every piece placed in screen pixels */
        #fan { left: 0px; top: 0px; width: 0px; height: 0px; }
        .skill { left: 0px; top: 0px; width: 260px; height: 30px; transform-origin: 100% 50%; }
        .skill img { left: 0px; top: 0px; width: 260px; height: 30px; }
        /* a charge's share of the plate (bar_N_K.png: the K-th of N), in the skill's colour */
        .sname { left: 18px; top: -3px; font-size: 29px; color: @text@; font-effect: shadow(2px 2px @shade@); }
        .have { left: 150px; top: 2px; width: 94px; text-align: right; font-size: 20px; color: @text@;
            font-effect: shadow(2px 2px @shade@); }
        .idesc { display: none; left: 16px; top: 27px; width: 230px; font-size: 18px; color: @text@;
            font-effect: shadow(2px 2px @shade@); }
        .tie { left: 0px; top: 0px; width: 256px; height: 48px; image-color: @dim@a0; transform-origin: 0% 50%; }
        #schain { left: 0px; top: 0px; width: 192px; height: 28px; transform-origin: 0% 50%; }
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


def sigil(name, size):
    """The enemy's emblem: a hoop of iron with four long thorns on the diagonals and four short ones between."""
    half, sub = size / 2, 4
    alpha = []
    for y in range(size):
        for x in range(size):
            inside = 0
            for j in range(sub):
                for i in range(sub):
                    u = (x + (i + 0.5) / sub - half) / half
                    v = (y + (j + 0.5) / sub - half) / half
                    r, a = math.hypot(u, v), math.degrees(math.atan2(v, u))
                    hit = 0.40 <= r <= 0.66
                    for turn, reach, wide in ((45, 0.99, 17.0), (0, 0.84, 11.0)):
                        off = abs((a - turn + 45) % 90 - 45)
                        if 0.66 < r < reach:
                            hit = hit or off < wide * (reach - r) / (reach - 0.66)
                    inside += hit
            alpha.append(inside / (sub * sub))
    png(name, size, size, alpha)


def tie(name):
    """From the fighter (left end) to a skill: a crisp hairline."""
    alpha = []
    for y in range(64):
        for x in range(256):
            fade = min(1.0, 0.1 + (x / 256.0) * 1.2)
            alpha.append(fade if y in (31, 32) else 0.0)
    png(name, 256, 64, alpha)


# the paper of the skills' rows, as the opening's cut-outs are (tools/gen_opening_art.py): torn along the top and
# bottom, with its fibre and a halftone. One sheet for all of them, so that a row's segments are torn as one piece
def sheet():
    rng = random.Random("skills")
    fibre = value_noise(WIDE + 8, TALL, 2, rng)
    blotch = value_noise(WIDE + 8, TALL, 17, rng)
    torn = []
    for _ in range(2):
        edge, drift = [], 1.0
        for x in range((WIDE + 8) // 4 + 2):
            drift = drift * 0.35 + rng.uniform(0.0, 3.6) * 0.65
            edge.append(drift)
        torn.append([edge[x // 4] + (edge[x // 4 + 1] - edge[x // 4]) * (x % 4) / 4 for x in range(WIDE + 8)])
    return fibre, blotch, torn[0], torn[1]


def slant(name, wide, left, right, paper=None):
    """The part of a row between `left` and `right` along its bottom edge, cut on the row's slant, cropped to its
    own width: where it starts in the row and how wide its picture is. paper: sheet()'s, torn and printed; white
    where the colour it is given in shows fully."""
    start = max(0, int(left))
    across = min(wide, int(math.ceil(right + LEAN))) - start
    alpha, colors = [], []
    cos, sin = math.cos(0.42), math.sin(0.42)
    for y in range(TALL):
        for x in range(across):
            inside = 0
            for j in range(4):
                for i in range(4):
                    px, py = start + x + (i + 0.5) / 4, y + (j + 0.5) / 4
                    top, bottom = (paper[2][int(px)], TALL - paper[3][int(px)]) if paper else (0, TALL)
                    inside += left <= px - LEAN * (TALL - py) / TALL <= right and top <= py <= bottom
            alpha.append(inside / 16)
            if paper:
                gx, at = start + x, y * (WIDE + 8) + start + x
                shade = 0.9 + (paper[0][at] - 0.5) * 0.2 + (paper[1][at] - 0.5) * 0.24
                # the halftone, thicker towards the foot
                u, v = (gx * cos + y * sin) % 5 - 2.5, (y * cos - gx * sin) % 5 - 2.5
                dot = min(1.0, max(0.0, 5 * 0.5 * (y / TALL) ** 1.5 - math.hypot(u, v) + 0.5))
                shade *= 1 - 0.34 * dot
                # the pale torn rim along the top
                if y < paper[2][gx] + 2.0:
                    shade = 1.25
                level = max(0, min(255, int(255 * shade)))
                colors.append((level, level, level))
    png(name, across, TALL, alpha, colors or None)
    return start, across


def bar(need, k, paper):
    """The k-th of `need` segments which make up a row, one for each charge."""
    share = (WIDE - LEAN) / need
    return slant("bar_%d_%d" % (need, k), WIDE, (k - 1) * share + GAP / 2, k * share - GAP / 2, paper)


def main():
    paper = sheet()
    bars = {(n, k): bar(n, k, paper) for n in sorted(set(NEEDS)) for k in range(1, n + 1)}
    tab = slant("skill_tab", WIDE, 0, 5)
    tie("skill_tie")
    sigil("foe_sigil", 128)
    astroid("rhythm_star", 128, 0.45)
    astroid("rhythm_flare", 192, 0.38, spurs=0.55)
    fan = ['    <div id="fan">']
    for i in range(1, len(SKILLS) + 1):
        fan.append('        %s' % img("skill_tie", "sl%d" % i, "tie"))
    fan.append('        %s' % img("chain_iron", "schain"))
    for i, name in enumerate(SKILLS, 1):
        need = NEEDS[i - 1]
        # the plate is its segments and nothing behind them, so that the scene shows through the gaps: each one a
        # layer in the accent colour, set off below it, the torn pale edge of the paper showing above, the black
        # segment and what has been charged of it
        parts = "".join(img("bar_%d_%d" % (need, k), "sk%d%s%d" % (i, layer, k), "bar",
                            "left: %dpx; top: %dpx; width: %dpx;" % (bars[need, k][0] + dx, dy, bars[need, k][1]))
                        for layer, dx, dy in (("u", 5, 4), ("r", 0, -2), ("b", 0, 0), ("_", 0, 0)) for k in range(1, need + 1))
        parts += img("skill_tab", "sk%dtab" % i, "tab", "width: %dpx;" % tab[1])
        fan.append('        <div class="skill" id="sk%d">%s<div class="sname" id="sk%dlabel">%s</div>'
                   '<div class="have" id="sk%dhave"></div><div class="idesc" id="sk%ddesc">%s</div></div>' % (
                       i, parts, i, name, i, i, DESCS[i - 1]))
    fan.append("    </div>")
    body = ['    <div id="lanes">']
    # an iron chain stands behind each cursor
    for x, name in ((MINE, "post0"), (FOE, "post1")):
        body.append('        %s' % img("chain_iron", name, "post", "left: %dpx; top: 746px;" % (x - 96)))
    for line, y in LINES.items():
        body.append('        <div class="line" id="line%d">' % line)
        body.append('            %s' % img("shard", cls="strip", style="top: %dpx;" % (y - 22)))
        body.append('            %s' % img("shard_tex", cls="grain", style="top: %dpx;" % (y - 22)))
        body.append('            <div class="wire" style="top: %dpx;"></div>' % (y - 1))
        body.append('            <div class="emblem" id="em%d">%s%s%s%s</div>' % (
            line, img("foe_sigil", cls="emback"), img("foe_sigil", cls="emface"), img("ring_fat", cls="emrim"),
            img("diamond", cls="emheart")))
        body.append('        </div>')
    for i in range(1, PLACES + 1):
        body.append('        <div class="place" id="pl%d">%s</div>' % (
            i, "".join('<div class="piece" id="pl%d_%d"></div>' % (i, k) for k in range(1, PIECES + 1))))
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
    body.append('        <div id="ward"></div><div id="grade"></div>')
    body.append("    </div>")
    body += fan
    body.append('    <div id="head">')
    body.append('        <div id="log"></div>')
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
