"""Writes battle.rml, hud.rml and hype.rml with the colours of palette.lua, and the colours of the hype
meter's levels (hype_theme.lua, and in the style sheets).

Run from anywhere: python game/stealth/ui/build.py (standard library only).
"""
import colorsys
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))


def palette():
    text = re.sub(r"--.*", "", open(os.path.join(HERE, "palette.lua"), encoding="utf-8").read())
    flat, _, chapters = text.partition("chapters")
    colors = dict(re.findall(r'(\w+)\s*=\s*"(#[0-9a-fA-F]{6})"', flat))
    found = re.findall(r'(\w+)\s*=\s*\{\s*base = "(#\w+)", raise = "(#\w+)", motif = "(\w+)"', chapters)
    family, file, scale = re.search(
        r'font = \{ family = "([^"]+)", file = "([^"]+)", scale = ([\d.]+)', flat).groups()
    return colors, found, (family, file, float(scale))


P, CHAPTERS, (FONT, FONT_FILE, FONT_SCALE) = palette()


def fill(template):
    """Replaces @name@ with that palette colour or the font, and scales the text sizes to the font."""
    template = re.sub(r"(font-size|line-height): (\d+)px",
                      lambda m: "%s: %dpx" % (m.group(1), round(int(m.group(2)) * FONT_SCALE)), template)
    names = dict(P, font=FONT, font_file=FONT_FILE)
    return re.sub(r"@(\w+)@", lambda m: names.get(m.group(1), m.group(0)), template)


# The hype meter (battle/hype_view.lua): levels 2 to 7 sharpen the palette a step at a time, the top
# one swaps it for purple with white accents and text
LEVELS = 8
TOP = dict(base="#2b0a57", raise_="#4a1c8c", shade="#14032e", text="#ffffff", dim="#e4d8ff", amber="#ffffff",
           rose="#ffffff", steel="#8a4be0", sand="#ffffff", snare="#ffffff", cymbal="#ffffff")
# what keeps its colours at every level: health bars and the red of being hurt
KEPT = (".hbplate", ".hbname", ".hbcut", "#hurtvig")


def sharper(color, heat):
    r, g, b = (int(color[i:i + 2], 16) / 255 for i in (1, 3, 5))
    h, light, sat = colorsys.rgb_to_hls(r, g, b)
    if sat < 0.5:  # strong accents only get purer: lighter, they would wash out
        light = max(0.0, min(1.0, 0.3 + (light - 0.3) * (1 + 0.4 * heat)))
    sat = min(1.0, sat * (1 + 0.9 * heat))
    return "#%02x%02x%02x" % tuple(round(c * 255) for c in colorsys.hls_to_rgb(h, light, sat))


def theme(level):
    """The palette at a level of the hype meter."""
    if level == LEVELS:
        return {name: TOP.get("raise_" if name == "raise" else name, value) for name, value in P.items()}
    return {name: sharper(value, (level - 1) / (LEVELS - 2)) for name, value in P.items()}


def theme_map(level):
    """What each colour of the palette and of the chapters turns into at a level."""
    to = theme(level)
    out = {value: to[name] for name, value in P.items()}
    for _, base, raised, _motif in CHAPTERS:
        out.setdefault(base, to["base"])
        out.setdefault(raised, to["raise"])
    return out


def hype_css(css, body):
    """For every level, the rules of a style sheet again in that level's colours, for body#<body>.hypeN.
    Text outlines and shadows stay: a new colour there would rasterise the font anew mid fight."""
    css = re.sub(r"/\*.*?\*/", "", css, flags=re.S)
    css = re.sub(r"@keyframes[^{]*\{(?:[^{}]*\{[^{}]*\})*\s*\}", "", css)
    out = []
    for level in range(2, LEVELS + 1):
        colors = theme_map(level)
        for selectors, block in re.findall(r"([^{}]+)\{([^{}]*)\}", css):
            kept = [s.strip() for s in selectors.split(",") if s.strip() not in KEPT
                    and s.strip().split()[-1] not in KEPT]
            found = re.findall(r"(?<![\w-])(color|background-color|image-color|border-\w+-color):\s*(#[0-9a-fA-F]{6})(\w*)",
                               block)
            found = [(p, colors[c], a) for p, c, a in found if c in colors]
            if not kept or not found:
                continue
            root = "body#%s.hype%d" % (body, level)
            scoped = [root + s[4:] if re.match(r"body(?![\w-])", s) else root + " " + s for s in kept]
            out.append("        %s { %s }" % (", ".join(scoped), " ".join("%s: %s%s;" % f for f in found)))
    return "\n".join(out) + "\n"


def classed(rml):
    """Moves the palette colours written on elements into classes, which a level can restyle."""
    names = {value: name for name, value in P.items()}
    used = {}

    def tag(match):
        text = match.group(0)
        found = re.search(r"image-color:(#[0-9a-fA-F]{6})([0-9a-fA-F]{2})?;", text)
        if not found or found.group(1) not in names:
            return text
        name = "k-%s%s" % (names[found.group(1)], "-" + found.group(2) if found.group(2) else "")
        used[name] = found.group(1) + (found.group(2) or "")
        text = text.replace(found.group(0), "")
        if ' class="' in text:
            return text.replace(' class="', ' class="%s ' % name)
        return re.sub(r"^<(\w+)", r'<\1 class="%s"' % name, text)

    rml = re.sub(r"<(?:img|div)\b[^>]*>", tag, rml)
    return rml, "".join("        .%s { image-color: %s; }\n" % item for item in sorted(used.items()))


def theme_lua():
    out = ["-- Written by build.py: what each colour turns into at each level of the hype meter", "return {"]
    out.append("\ttopFrame = %s, -- TOP_FRAME in build.py" % ("true" if TOP_FRAME else "false"))
    out.append('\tsoft = "%s",' % SOFT)
    for level in range(2, LEVELS + 1):
        out.append("\t[%d] = {" % level)
        out += ['\t\t["%s"] = "%s",' % item for item in sorted(theme_map(level).items())]
        out.append("\t},")
    return "\n".join(out + ["}"]) + "\n"


def hype():
    """The hype meter: nothing but the level's name, set hard and slanted over a copy of itself in an accent,
    with a thin rule under it (battle/hype_view.lua colours, sizes and moves it)."""
    css = """        body { font-family: @font@; color: @text@; width: 100%; height: 100%; pointer-events: none; }
        div { display: block; position: absolute; }
        /* laid over the screen's right top corner (battle/hype_view.lua) */
        #badge { left: 0px; top: 0px; width: 446px; height: 150px; transform-origin: 100% 0%; }
        #hname, #hback { left: 0px; top: 30px; width: 416px; text-align: right; font-size: 58px; white-space: nowrap; }
        /* no backing: the outline keeps it readable over anything */
        #hname { font-effect: outline(3px @shade@); }
        span { display: inline-block; }
        span.gap { width: 16px; height: 1px; }
        #hrule { left: 416px; top: 104px; width: 0px; height: 3px; transform: skewX(-40deg); }
        /* what the level does */
        #heffect { left: 0px; top: 108px; width: 404px; text-align: right; font-size: 24px;
            font-effect: outline(2px @shade@); white-space: nowrap; }
"""
    body = '<div id="hback"></div><div id="hname"></div><div id="hrule"></div><div id="heffect"></div>'
    sheet = fill(css)
    return ("<rml>\n<head>\n    <title>Hype</title>\n    <style>\n%s%s    </style>\n</head>\n"
            '<body id="hype">\n<div id="badge">%s</div>\n</body>\n</rml>\n') % (sheet, hype_css(sheet, "hype"), body)


def chapter_css():
    css = []
    for name, base, raised, motif in CHAPTERS:
        css.append("""        body.%(n)s .ink { image-color: %(b)sf2; }
        body.%(n)s .solid { background-color: %(b)sf4; }
        body.%(n)s .track, body.%(n)s .bar, body.%(n)s .choice { background-color: %(r)s; }
        body.%(n)s .motif { decorator: image(img/%(m)s.png); }""" % dict(n=name, b=base, r=raised, m=motif))
    return "\n".join(css)


def img(src, x, y, w, h, color=None, cls="", ident=""):
    st = "left:%dpx;top:%dpx;width:%dpx;height:%dpx;" % (x, y, w, h)
    if color:
        st += "image-color:%s;" % color
    return '<img src="img/%s.png" style="%s"%s%s/>' % (
        src, st, ' class="%s"' % cls if cls else "", ' id="%s"' % ident if ident else "")


def tex(shard, x, y, w, h):
    """The texture of a black shard, laid over it."""
    return img(shard + "_tex", x, y, w, h, P["text"])


def motif(x, y, w, h, color, ident=""):
    return '<div class="motif"%s style="left:%dpx;top:%dpx;width:%dpx;height:%dpx;image-color:%s;"></div>' % (
        ' id="%s"' % ident if ident else "", x, y, w, h, color)


BATTLE_CSS = """        body { font-family: @font@; font-size: 22px; color: @text@; width: 100%; height: 100%; pointer-events: none; }
        div { display: block; position: absolute; }
        img { display: block; position: absolute; }
        .group { display: none; left: 0px; top: 0px; transform-origin: 0px 0px; }
        .t { white-space: nowrap; }
        .ink { image-color: @base@f2; }
        .motif { decorator: image(img/motif_ward.png); }

        #vig, #dim, #flash, #hurtvig { display: none; left: 0px; top: 0px; }
        #dim { background-color: @shade@ec; }
        #flash { background-color: @text@; }
        #vig { image-color: @shade@a0; }
        #hurtvig { image-color: @rose@; }

        /* the upright bars: health and ether, each a column cut into blocks, its group's corner at the middle of
           its foot, with the name in black on a white slab under it and no numbers (battle/ui.lua) */
        .hb { width: 0px; height: 0px; }
        .hbpart { left: 0px; top: 0px; width: 0px; height: 0px; }
        .hbcut { display: none; left: 0px; top: 0px; width: 0px; height: 2px; background-color: @base@; }
        .hbplate { top: 12px; height: 34px; background-color: @text@; transform: skewX(-20deg); }
        .hbname { top: 9px; text-align: center; font-size: 23px; color: @base@; white-space: nowrap; }
        /* how a cast kept the beat, over the ether meter: violet and slanted, unlike a parry's grade */
        #ethword { display: none; left: -90px; top: 0px; width: 180px; text-align: center; white-space: nowrap;
            font-size: 30px; font-effect: outline(4px @shade@); transform-origin: 50% 50%; }
        /* floating numbers, with no words: how hard the blow was is told by size, a slab behind and an accent
           copy (battle/ui.lua) */
        .dmg { display: none; width: 360px; height: 200px; }
        .dbg { left: 40px; top: 56px; width: 280px; height: 100px; background-color: @base@f0;
            border-bottom-width: 6px; border-bottom-color: @text@; transform: skewX(-20deg); }
        .dnum, .dback { left: 0px; top: 10px; width: 360px; text-align: center; font-size: 120px; }
        .dnum { font-effect: outline(6px @shade@); }

        /* banners */
        #splash, #result { width: 1600px; height: 900px; }
        .layer { left: 0px; width: 1600px; text-align: center; }
        #s1, #s2, #s3 { top: 405px; font-size: 95px; }
        #s1 { color: @steel@; }
        #s2 { color: @rose@; }
        #s3 { color: @text@; font-effect: outline(4px @shade@); }
        #r1, #r2, #r3 { top: 250px; font-size: 230px; }
        #r1 { color: @steel@; }
        #r2 { color: @rose@; }
        #r3 { color: @text@; font-effect: shadow(8px 8px @shade@); }
        #rmotif.caught { decorator: image(img/motif_bars.png); }
        #rsubbox { left: 330px; top: 566px; width: 940px; height: 74px; }
        #rsubbg { left: 0px; top: 0px; width: 940px; height: 74px; }
        #rsub { left: 0px; top: 16px; width: 940px; text-align: center; font-size: 36px; color: @text@; }
        #victory { display: none; width: 620px; height: 320px; }
        #vtitle { left: 30px; top: 0px; font-size: 128px; color: @text@; font-effect: shadow(7px 7px @rose@); }
        #vlinebox { left: 0px; top: 158px; width: 540px; height: 60px; }
        #vline { left: 36px; top: 14px; font-size: 26px; color: @text@; }
        #vxp { left: 40px; top: 228px; font-size: 62px; color: @amber@; font-effect: outline(4px @shade@); }
"""


# ETHEREAL shows a plain soft purple vignette in place of the hype meter's frame. True brings back the frame
# there, in purple: set it and run this script, which then draws that art too (ui/gen_art.py)
TOP_FRAME = False
# the colour the fight's own vignette turns at ETHEREAL (battle/hype_view.lua)
SOFT = "#4a1c8c"

# copies of the strip along each edge: enough for the longest screen (battle/hype_view.lua)
TILES = 8


def iron():
    """The frame which closes in on a fight with the hype meter, under all the rest of the fight's UI, and which
    battle/hype_view.lua sizes and places: ui/img/frame.png along the edges with corner.png over the corners."""
    looks = ["", "_top"] if TOP_FRAME else [""]
    # nothing to see: they load the pictures with the fight's opening card, not when a level first needs them
    out = [img(name + look, 0, 0, 0, 0) for look in looks for name in ("frame", "corner")]
    out += ['<div class="ironstrip" id="iron%s%d"></div>' % (edge, i + 1) for edge in "lrtb" for i in range(TILES)]
    out += ['<div class="ironcorner" id="ironc%d"></div>' % (i + 1) for i in range(4)]
    return '<div id="iron" class="group">%s</div>' % "".join(out)


def iron_css():
    css = """        .ironstrip { left: 0px; top: 0px; decorator: image(img/frame.png); }
        .ironcorner { left: 0px; top: 0px; decorator: image(img/corner.png); }
"""
    if TOP_FRAME:
        css += """        body#battle-ui.hype8 .ironstrip { decorator: image(img/frame_top.png); }
        body#battle-ui.hype8 .ironcorner { decorator: image(img/corner_top.png); }
"""
    return css


# the most blocks in an upright bar (battle/ui.lua): the lines which cut them are one fewer
BLOCKS = 50


def battle():
    o = []
    a = o.append
    a('<rml>\n<head>\n    <title>Battle UI</title>')
    a(fill('    <script>\n        rmlui:LoadFontFace("@font_file@")\n    </script>\n    <style>'))
    sheet = fill(BATTLE_CSS) + iron_css() + chapter_css()
    a(sheet)
    head = len(o)
    a('    </style>\n</head>\n<body id="battle-ui">')
    a('<img id="vig" src="img/vignette.png"/>' + iron() + '<img id="hurtvig" src="img/vignette.png"/><div id="dim"></div>')

    def upright(name, layers, blocks):
        return "".join('<div class="hbpart" id="%s%s"></div>' % (name, layer) for layer in layers) + "".join(
            '<div class="hbcut" id="%scut%d"></div>' % (name, n) for n in range(1, blocks))

    for u in range(4):
        a('<div class="hb group" id="hb%d">%s<div class="hbplate" id="hb%dplate"></div>'
          '<div class="hbname" id="hb%dname"><span id="hb%dword"></span></div></div>' % (
              u, upright("hb%d" % u, ("track", "lag", "fill"), BLOCKS), u, u, u))
    a('<div class="hb group" id="eth">%s<div class="hbpart" id="ethmark"></div><div id="ethword"></div></div>' % upright(
        "eth", ("track", "fill"), 10))

    for i in range(1, 13):
        a('<div class="dmg group" id="d%d"><div class="dbg" id="d%dbg"></div><div class="t big dback" id="d%dback"></div>'
          '<div class="t big dnum" id="d%dnum"></div></div>' % (i, i, i, i))

    a('<div id="splash" class="group">')
    a(img("burst", 300, -50, 1000, 1000, P["text"] + "48", ident="sburst"))
    for i in range(1, 9):
        a(img("shard", 570, 415, 460, 70, P["text"], ident="sc%d" % i))
    a(img("band", -300, 300, 2200, 300, cls="ink", ident="sband1"))
    a(img("band", -300, 330, 2200, 240, P["rose"], ident="sband2"))
    a(img("tex_strip", -300, 390, 2200, 110, P["shade"] + "b0", ident="stex"))
    a(img("slash", -100, 540, 1800, 90, P["text"], ident="sslash"))
    a(img("glitch", 200, 250, 500, 110, P["steel"], ident="sg1"))
    a(img("glitch", 950, 550, 500, 110, P["amber"], ident="sg2"))
    a('<div class="t big layer" id="s1"></div><div class="t big layer" id="s2"></div>'
      '<div class="t big layer" id="s3"></div></div>')

    a('<div id="result" class="group">')
    a(motif(-200, -60, 2000, 1000, P["steel"] + "58", ident="rmotif"))
    a(img("tex_panel", -200, -60, 2000, 1000, P["text"] + "c0"))
    a(img("burst", 250, -100, 1100, 1100, P["text"] + "12"))
    a(img("band", -300, 200, 2200, 380, P["steel"], ident="rband1"))
    a(img("hazard", -100, 196, 1800, 26, P["amber"], ident="rhaz"))
    a('<div class="t big layer" id="r1"></div><div class="t big layer" id="r2"></div><div class="t big layer" id="r3"></div>')
    a('<div id="rsubbox">%s<div class="t head" id="rsub"></div></div></div>' % (
        img("shard_l", 0, 0, 940, 74, cls="ink", ident="rsubbg") + tex("shard_l", 0, 0, 940, 74)))

    a('<div id="victory" class="group"><div class="t big" id="vtitle"></div>')
    a('<div id="vlinebox">%s<div class="t mono" id="vline"></div></div>' % (
        img("shard_l", 0, 0, 540, 60, cls="ink") + tex("shard_l", 0, 0, 540, 60)))
    a('<div class="t big" id="vxp"></div></div>')

    for i, c in enumerate(("base", "rose", "base", "steel", "base"), 1):
        a('<img id="w%d" src="img/band.png" style="display:none;left:0px;top:0px;image-color:%s;"/>' % (i, P[c]))
    a('<div id="flash"></div>')
    a('</body>\n</rml>\n')
    body, colors = classed("\n".join(o[head:]))
    return "\n".join(o[:head] + [colors + hype_css(sheet + colors, "battle-ui") + body])


HUD = """<rml>
<head>
    <title>Raid HUD</title>
    <script>
        rmlui:LoadFontFace("@font_file@")
    </script>
    <style>
        body { font-family: @font@; font-size: 22px; color: @text@; width: 100%; height: 100%; pointer-events: none; }
        /* what the mouse can take (scripts/mouse.lua) */
        .choice, #pause { pointer-events: auto; }
        div, p, h1 { display: block; }
        img { display: block; position: absolute; }
        .motif { display: block; position: absolute; decorator: image(img/motif_ward.png); }
        .ink { image-color: @base@f2; }
        .solid { background-color: @base@f6; }
        .grain { display: block; position: absolute; left: 0px; top: 0px; width: 100%; height: 100%;
            decorator: image(img/tex_panel.png); image-color: @text@; }
        #objective, #hint { decorator: image(img/tex_strip.png); image-color: @text@; }

        /* the only idle motion: the two things waiting for the player */
        @keyframes breathe { from { opacity: 1; } to { opacity: 0.7; } }


        /* the cut into and out of a fight's hub (scripts/shutter.lua) */
        #shutA, #shutB { display: none; position: absolute; left: 0px; width: 100%; height: 0%;
            background-color: @shade@; }
        #shutA { top: 0px; border-bottom-width: 6px; border-bottom-color: @sand@; }
        #shutB { bottom: 0px; border-top-width: 6px; border-top-color: @sand@; }

        #objective {
            position: absolute; right: 30px; top: 34px; max-width: 580px;
            padding: 12px 30px 12px 30px; text-align: right;
            font-family: @font@; font-size: 27px; color: @text@;
            border-left-width: 16px; border-left-color: @sand@;
            transform: rotate(-2deg);
        }

        #hint {
            position: absolute; left: 24px; bottom: 28px; max-width: 90%;
            padding: 8px 18px; font-family: @font@; font-size: 17px; color: @dim@;
            border-left-width: 10px; border-left-color: @steel@;
        }
        body.battle #hint { left: 16px; }

        #prompt {
            position: absolute; left: 20%; width: 60%; bottom: 17%; text-align: center;
            font-family: @font@; font-size: 40px; color: @amber@;
            font-effect: outline(4px @shade@);
            animation: 1.1s sine-in-out infinite alternate breathe;
        }

        /* what an enemy says in a fight: a hard slanted slab with a thin rule, the name cut out of it, bottom
           middle between the two health bars (ui/subtitle.lua sizes its letters by the screen; everything
           here is in em of that) */
        #bark { display: none; position: absolute; left: 30%; width: 40%; bottom: 3%; font-size: 30px;
            text-align: center; }
        #barkbox { position: relative; padding: 0em 1em 0.25em 1em; }
        #barkslab { position: absolute; left: 0px; top: 0.55em; right: 0px; bottom: 0px; background-color: @base@f0;
            border-left-width: 6px; border-left-color: @rose@; border-right-width: 2px; border-right-color: @text@;
            transform: skewX(-16deg); }
        #barkplate { position: relative; text-align: left; height: 1em; }
        #barkwho { display: inline-block; position: relative; margin-left: 0.4em; padding: 0em 0.7em; font-size: 0.75em;
            line-height: 1.25em; color: @base@; background-color: @text@; transform: skewX(-16deg); }
        #barkline { position: relative; line-height: 1.1em; color: @text@; }

        /* what enemies shout while you explore: scraps cut out and pasted together, which ui/scraps.lua places beside whoever
           says it. They hold still: nothing here moves by itself */
        #scraps { position: absolute; left: 0px; top: 0px; width: 100%; height: 100%; }
        .scrap {
            display: block; visibility: hidden; position: absolute; left: 0px; top: 0px; padding: 0.02em 0.3em 0.06em 0.3em;
            white-space: nowrap; line-height: 1em; color: @base@;
            decorator: image(img/paper.png); image-color: @text@;
        }
        .scrap.card { image-color: @sand@; }
        .scrap.iron { image-color: @base@; color: @text@; }
        .scrap.blood { image-color: @rose@; }
        .scrap.who { image-color: @base@; color: @rose@; }
        /* a black one needs an edge to be seen against the dark */
        .edge { display: block; visibility: hidden; position: absolute; left: 0px; top: 0px; decorator: image(img/paper.png);
            image-color: @sand@; }

        .panel {
            position: absolute; left: 18%; width: 56%; padding: 30px 4% 26px 4%;
            border-left-width: 18px; border-left-color: @steel@;
            border-right-width: 8px; border-right-color: @rose@;
        }
        .panel p { position: relative; margin: 0px 0px 12px 0px; }
        .panel .motif { left: 0px; top: 0px; width: 100%; height: 100%; image-color: @sand@26; }
        .chain { position: absolute; left: 0px; top: -14px; width: 100%; height: 26px;
            decorator: image(img/chain.png); image-color: @steel@; }
        #caught .chain { image-color: @rose@; }
        #ending .chain { image-color: @sand@; }
        h1 {
            position: relative; font-family: @font@; font-size: 66px; margin-bottom: 14px;
            font-effect: shadow(5px 4px @steel@);
        }
        .continue { position: relative; font-family: @font@; color: @amber@; font-size: 18px; }

        #card { top: 17%; text-align: center; transform: rotate(-1.2deg); }
        #card .continue { animation: 1.4s sine-in-out infinite alternate breathe; }
        /* a conversation: a strip torn from a page, pinned up on two chains, its name cut in iron.
           ui/portraits.lua sets its font size by the screen: everything here is in em of that */
        #dialogue {
            display: none; position: absolute; left: 22%; width: 56%; bottom: 7%; padding: 0.55em 4% 0.3em 4%;
            font-size: 32px; color: @base@; decorator: image(img/paper_fill.png); image-color: @text@;
        }
        .tear { position: absolute; left: 0px; width: 100%; height: 0.5em; image-color: @text@; }
        #teartop { top: -0.48em; decorator: image(img/paper_top.png); }
        #tearbottom { bottom: -0.48em; decorator: image(img/paper_bottom.png); }
        .hang { position: absolute; top: -1.75em; width: 2.9em; height: 0.6em; }
        #hangleft { left: -0.85em; transform: rotate(68deg); }
        #hangright { right: -0.85em; transform: rotate(112deg); }
        .pin { position: absolute; top: -0.3em; width: 0.62em; height: 0.62em; }
        #pinleft { left: 0.3em; }
        #pinright { right: 0.3em; }
        #speaker {
            position: absolute; right: 1.4em; top: -1.15em; padding: 0em 0.6em 0.02em 0.6em;
            font-size: 1.2em; line-height: 1.1em; color: @text@; background-color: @base@;
            border-bottom-width: 0.1em; border-bottom-color: @rose@; transform: rotate(-2deg);
        }
        #line { position: relative; margin-bottom: 0.25em; line-height: 1.05em; }
        .choice {
            display: none; position: relative; margin: 0.18em 0em; padding: 0.12em 0.7em 0.16em 0.7em;
            font-size: 0.86em; line-height: 1.05em; color: @text@;
            decorator: image(img/paper.png); image-color: @base@;
        }
        #continue { position: relative; font-size: 0.6em; color: @raise@; text-align: right; padding-right: 1.8em; }
        #advance { right: 0.6em; bottom: 0.1em; width: 0.8em; height: 0.8em; image-color: @base@; }
        /* the choice the pad is on */
        body div.choice.picked { image-color: @amber@; color: @base@; }
        img.glyph { display: inline-block; position: static; vertical-align: middle; }
        #pause { top: 4%; left: 30%; width: 32%; display: none; z-index: 20; }
        #pause h1 { font-size: 52px; margin-bottom: 8px; text-align: center; }
        .prow {
            display: block; position: relative; margin: 5px 0px; padding: 7px 18px; font-family: @font@;
            font-size: 22px; color: @text@; background-color: @raise@; border-left-width: 8px;
            border-left-color: @amber@;
        }
        body div.prow.picked { background-color: @amber@; color: @shade@; border-left-color: @rose@; }
        .prow .less, .prow .value, .prow .more {
            display: none; position: absolute; top: 0px; bottom: 0px; padding-top: 7px; text-align: center;
        }
        .prow .less { right: 100px; width: 40px; }
        .prow .value { right: 48px; width: 52px; }
        .prow .more { right: 8px; width: 40px; }
        #pause .continue { text-align: center; margin-top: 12px; }

        /* the player's own lines: name on the left, as their portrait is, in the calm accent */
        #dialogue.hero #speaker { right: auto; left: 1.4em; border-bottom-color: @sand@; }

        /* GAME sets these on #dialogue when the text advances / somebody else starts talking */
        @keyframes line-in { from { opacity: 0.1; } to { opacity: 1; } }
        #dialogue.line-change #line { animation: 0.22s cubic-out line-in; }
        @keyframes plate-left {
            from { background-color: @sand@; }
            to { background-color: @base@; } }
        @keyframes plate-right {
            from { background-color: @rose@; }
            to { background-color: @base@; } }
        /* the plate's own motion is raid.lua's (ui/ease.lua) */
        #dialogue.speaker-change #speaker { animation: 0.34s cubic-out plate-right; }
        #dialogue.hero.speaker-change #speaker { animation: 0.34s cubic-out plate-left; }

        /* who is talking (ui/portraits.lua places them); before the strip, which covers their edges */
        #portrait-left, #portrait-right { display: none; }

        #caught { top: 32%; text-align: center; display: none; border-left-color: @rose@; transform: rotate(-1.5deg); }
        #caught h1 { font-size: 100px; color: @rose@; font-effect: shadow(6px 4px @shade@); }
        #caught .motif { decorator: image(img/motif_bars.png); image-color: @rose@30; }
        #ending { top: 26%; text-align: center; display: none; transform: rotate(-1deg); border-left-color: @amber@; }
        #ending h1 { font-size: 96px; color: @amber@; }
        #ending .motif { decorator: image(img/motif_facets.png); image-color: @amber@28; }
@chapters
    </style>
</head>

<body id="raid-hud">
    <div id="objective" class="solid"></div>
    <div id="hint" class="solid">WASD move - Shift run - Mouse or arrows look - E surprise attack - Esc pause - R restart</div>
    <div id="prompt"></div>
    <div id="scraps"></div>
    <div id="bark">
        <div id="barkbox">
            <div id="barkslab"></div>
            <div id="barkplate"><div id="barkwho"></div></div>
            <div id="barkline"></div>
        </div>
    </div>
    <div id="card" class="panel solid">
        <div class="motif"></div>
        <div class="grain"></div>
        <div class="chain"></div>
        <h1 id="title"></h1>
        <p id="card1"></p>
        <p id="card2"></p>
        <p id="card3"></p>
        <p id="card4"></p>
        <p class="continue" id="cardkeys">&gt;&gt; Click or press Enter - 1 to 4 picks a chapter</p>
    </div>
    <img id="portrait-left"/>
    <img id="portrait-right"/>
    <div id="dialogue">
        <img class="hang" id="hangleft" src="img/chain_iron.png"/>
        <img class="hang" id="hangright" src="img/chain_iron.png"/>
        <div class="tear" id="teartop"></div>
        <div class="tear" id="tearbottom"></div>
        <img class="pin" id="pinleft" src="img/pin.png"/>
        <img class="pin" id="pinright" src="img/pin.png"/>
        <div id="speaker"></div>
        <div id="line"></div>
        <div id="choice1" class="choice" hit="choice:1"></div>
        <div id="choice2" class="choice" hit="choice:2"></div>
        <div id="choice3" class="choice" hit="choice:3"></div>
        <div id="continue"></div>
        <img id="advance" src="img/shackle.png"/>
    </div>
    <div id="caught" class="panel solid">
        <div class="chain"></div>
        <div class="motif"></div>
        <div class="grain"></div>
        <h1>CAUGHT</h1>
        <p>The lantern found you. Try that again...</p>
    </div>
    <div id="ending" class="panel solid">
        <div class="chain"></div>
        <div class="motif"></div>
        <div class="grain"></div>
        <h1 id="ending_title">THE END</h1>
        <p id="ending_text">The Diamond is dark. Across the islands, sleepers are waking and remembering who they are.</p>
        <p class="continue" id="endingkeys">Click or press Enter to play again from the first chapter</p>
    </div>
    <div id="pause" class="panel solid">
        <h1>PAUSED</h1>
        <div id="pause1" class="prow" hit="pause:1"><span id="pausel1"></span>
            <div id="pauseless1" class="less" hit="less:1">&lt;</div><div id="pausev1" class="value"></div>
            <div id="pausemore1" class="more" hit="more:1">&gt;</div></div>
        <div id="pause2" class="prow" hit="pause:2"><span id="pausel2"></span>
            <div id="pauseless2" class="less" hit="less:2">&lt;</div><div id="pausev2" class="value"></div>
            <div id="pausemore2" class="more" hit="more:2">&gt;</div></div>
        <div id="pause3" class="prow" hit="pause:3"><span id="pausel3"></span>
            <div id="pauseless3" class="less" hit="less:3">&lt;</div><div id="pausev3" class="value"></div>
            <div id="pausemore3" class="more" hit="more:3">&gt;</div></div>
        <div id="pause4" class="prow" hit="pause:4"><span id="pausel4"></span>
            <div id="pauseless4" class="less" hit="less:4">&lt;</div><div id="pausev4" class="value"></div>
            <div id="pausemore4" class="more" hit="more:4">&gt;</div></div>
        <div id="pause5" class="prow" hit="pause:5"><span id="pausel5"></span>
            <div id="pauseless5" class="less" hit="less:5">&lt;</div><div id="pausev5" class="value"></div>
            <div id="pausemore5" class="more" hit="more:5">&gt;</div></div>
        <div id="pause6" class="prow" hit="pause:6"><span id="pausel6"></span>
            <div id="pauseless6" class="less" hit="less:6">&lt;</div><div id="pausev6" class="value"></div>
            <div id="pausemore6" class="more" hit="more:6">&gt;</div></div>
        <div id="pause7" class="prow" hit="pause:7"><span id="pausel7"></span>
            <div id="pauseless7" class="less" hit="less:7">&lt;</div><div id="pausev7" class="value"></div>
            <div id="pausemore7" class="more" hit="more:7">&gt;</div></div>
        <div id="pause8" class="prow" hit="pause:8"><span id="pausel8"></span>
            <div id="pauseless8" class="less" hit="less:8">&lt;</div><div id="pausev8" class="value"></div>
            <div id="pausemore8" class="more" hit="more:8">&gt;</div></div>
        <div id="pause9" class="prow" hit="pause:9"><span id="pausel9"></span>
            <div id="pauseless9" class="less" hit="less:9">&lt;</div><div id="pausev9" class="value"></div>
            <div id="pausemore9" class="more" hit="more:9">&gt;</div></div>
        <p id="pausekeys" class="continue"></p>
    </div>
    <div id="shutA"></div>
    <div id="shutB"></div>
</body>
</rml>
"""


def main():
    if TOP_FRAME:
        import gen_art
        gen_art.frame()
    hud = fill(HUD).replace("\n@chapters\n", "\n" + re.sub(r", body\.\w+ \.choice", "", chapter_css()) + "\n")
    style = hud[hud.index("<style>") + 7:hud.index("    </style>")]
    hud = hud.replace("    </style>", hype_css(style, "raid-hud") + "    </style>")
    for name, text in (("battle.rml", battle()), ("hud.rml", hud), ("hype.rml", hype()), ("hype_theme.lua", theme_lua())):
        with open(os.path.join(HERE, name), "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
    print("wrote battle.rml, hud.rml, hype.rml and hype_theme.lua with %d level variants" % len(CHAPTERS))


if __name__ == "__main__":
    main()
