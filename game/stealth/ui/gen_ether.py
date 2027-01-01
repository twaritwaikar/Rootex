"""Writes ui/ether.rml: the HUD of the ether combat (battle/ether_view.lua moves and fills it): two lanes
of notes on iron and chain, the ether meter, the skills and Fervor. Colours and font from palette.lua; the
health bars are the other fights' (battle.rml).

Run from anywhere: python game/stealth/ui/gen_ether.py (standard library only).
"""
import os
import re

from build import FONT, HERE, P, hype_css

NOTES = 40
BURSTS = 8

STYLE = """
        body { font-family: @font@; color: @text@; width: 100%; height: 100%; pointer-events: none; }
        div { display: block; position: absolute; }
        img { display: block; position: absolute; }
        img.glyph { display: inline-block; position: static; vertical-align: middle; }
        /* design pixels of a 1600 x 900 picture; each group is placed and scaled as a whole */
        #lanes, #head, #side { left: 0px; top: 0px; width: 0px; height: 0px; transform-origin: 0px 0px; }
        .ink { image-color: @base@f0; }
        .lane { left: 0px; width: 1140px; height: 72px; }
        .chain { left: 0px; width: 1140px; height: 16px; image-color: @steel@; }
        .label { left: 8px; width: 96px; height: 72px; line-height: 72px; text-align: center; font-size: 30px;
            color: @dim@; }
        #strike { left: 130px; top: -12px; width: 40px; height: 206px; }
        #strikeiron { left: -83px; top: 83px; width: 206px; height: 40px; transform: rotate(90deg); image-color: @sand@; }
        .head { display: none; width: 44px; height: 44px; left: 0px; top: 0px; }
        .calm { left: 5px; top: 5px; width: 34px; height: 34px; }
        .rim { left: 0px; top: 0px; width: 44px; height: 44px; image-color: @shade@; }
        .angry { left: -8px; top: -8px; width: 60px; height: 60px; transform: rotate(180deg); }
        .angryrim { left: -13px; top: -13px; width: 70px; height: 70px; transform: rotate(180deg);
            image-color: @shade@; }
        .tail { display: none; left: 0px; top: 0px; height: 18px; }
        /* the other fights' beat star (battle/rhythm_ui.lua moves it), one to a lane */
        .star, .flare { display: none; left: 0px; top: 0px; transform-origin: 50% 50%; }
        .star { width: 128px; height: 128px; }
        .starback { image-color: @shade@; }
        .flare { width: 192px; height: 192px; }
        .burst { display: none; left: 0px; top: 0px; width: 110px; height: 110px; }
        #title { left: -500px; top: 0px; width: 1000px; text-align: center; font-size: 40px;
            font-effect: outline(4px @shade@); }
        #etherbox { left: -260px; top: 50px; width: 520px; height: 22px; background-color: @base@e0;
            border-width: 2px; border-color: @steel@; }
        #etherbar { left: 0px; top: 0px; width: 0px; height: 22px; background-color: @amber@; }
        #etherticks { left: 0px; top: 0px; width: 520px; height: 22px; }
        #ethertext { left: -260px; top: 78px; width: 520px; text-align: center; font-size: 24px;
            font-effect: outline(3px @shade@); }
        .skill { left: 0px; width: 250px; height: 52px; background-color: @base@e0; border-left-width: 10px;
            border-left-color: @steel@; }
        .skill.next { background-color: @raise@f0; border-left-color: @amber@; }
        .skill div { top: 0px; height: 52px; line-height: 52px; }
        .sname { left: 44px; width: 130px; font-size: 30px; color: @dim@; }
        .skill.next .sname { color: @text@; }
        .skey { left: 8px; width: 30px; text-align: center; font-size: 26px; color: @dim@; }
        .sneed { left: 176px; width: 66px; text-align: right; font-size: 24px; color: @sand@; }
        .snow { left: 262px; width: 90px; font-size: 22px; color: @amber@; font-effect: outline(3px @shade@); }
        #fervorname { left: 0px; top: 180px; width: 260px; font-size: 24px; font-effect: outline(3px @shade@); }
        #fervorbox { left: 0px; top: 212px; width: 260px; height: 14px; background-color: @base@e0; }
        #fervorbar { left: 0px; top: 0px; width: 0px; height: 14px; background-color: @rose@; }
        #log { left: 0px; top: 236px; width: 340px; font-size: 22px; font-effect: outline(3px @shade@); }
"""


def img(name, ident="", cls="", style=""):
    return '<img%s%s src="img/%s.png"%s/>' % (
        ' id="%s"' % ident if ident else "", ' class="%s"' % cls if cls else "", name,
        ' style="%s"' % style if style else "")


def main():
    body = ['    <div id="lanes">']
    for lane, top in enumerate((0, 104)):
        body.append('        <div class="lane" style="top: %dpx;">%s%s</div>' % (
            top, img("shard", cls="ink", style="left: -30px; top: 0px; width: 1200px; height: 72px;"),
            img("shard_tex", style="left: -30px; top: 0px; width: 1200px; height: 72px; image-color: #ece6da;")))
        body.append('        %s' % img("chain", cls="chain", style="top: %dpx;" % (top - 8)))
        body.append('        %s' % img("chain", cls="chain", style="top: %dpx;" % (top + 64)))
        body.append('        <div class="label" id="label%d" style="top: %dpx;"></div>' % (lane, top))
    body.append('        <div id="strike">%s</div>' % img("chain_iron", ident="strikeiron"))
    for lane in (0, 1):
        body.append('        %s' % img("rhythm_star", "starback%d" % lane, "star starback"))
        body.append('        %s' % img("rhythm_star", "star%d" % lane, "star"))
        body.append('        %s' % img("rhythm_flare", "flare%d" % lane, "flare"))
    for i in range(1, NOTES + 1):
        body.append('        <div class="tail" id="t%d"></div>' % i)
    for i in range(1, NOTES + 1):
        body.append('        <div class="head" id="n%d">%s%s%s%s</div>' % (
            i, img("dot", "nr%d" % i, "rim"), img("dot", "nc%d" % i, "calm"),
            img("fang", "nR%d" % i, "angryrim"), img("fang", "na%d" % i, "angry")))
    for i in range(1, BURSTS + 1):
        body.append('        <img class="burst" id="b%d" src="img/glint.png"/>' % i)
    body.append("    </div>")
    body.append('    <div id="head">')
    body.append('        <div id="title"></div>')
    body.append('        <div id="etherbox"><div id="etherbar"></div></div>')
    body.append('        <div id="ethertext"></div>')
    body.append("    </div>")
    body.append('    <div id="side">')
    for i, name in enumerate(("STRIKE", "RAGE", "FLOOD"), 1):
        body.append('        <div class="skill" id="s%d" style="top: %dpx;"><div class="skey" id="key%d">%d</div>'
                    '<div class="sname">%s</div><div class="sneed" id="need%d"></div>'
                    '<div class="snow" id="now%d"></div></div>' % (i, (i - 1) * 58, i, i, name, i, i))
    body.append('        <div id="fervorname"></div>')
    body.append('        <div id="fervorbox"><div id="fervorbar"></div></div>')
    body.append('        <div id="log"></div>')
    body.append("    </div>")
    page = """<rml>
<head>
    <title>Ether combat</title>
    <!-- written by gen_ether.py -->
    <style>%s    </style>
</head>
<body id="ether">
%s
</body>
</rml>
""" % (STYLE, "\n".join(body))
    with open(os.path.join(HERE, "ether.rml"), "w", encoding="utf-8", newline="\n") as f:
        # the palette's colours and font; the sizes are design pixels as written
        page = re.sub(r"@(\w+)@", lambda m: dict(P, font=FONT)[m.group(1)], page)
        # and the same rules again in the colours of each of the hype meter's levels
        style = page[page.index("<style>") + 7:page.index("    </style>")]
        f.write(page.replace("    </style>", hype_css(style, "ether") + "    </style>"))


if __name__ == "__main__":
    main()
