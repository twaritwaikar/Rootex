"""Writes battle.rml, hud.rml and hype.rml with the colours of palette.lua, and the colours of the hype
meter's levels (hype_theme.lua, and in the style sheets; gen_rhythm.py uses the same).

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
# what keeps its colours at every level: health bars, action points and the red of being hurt
KEPT = (".track", ".elag", ".ehp", "#plag", "#phpbar", "#aplabel", "#hurtvig")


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
    """The hype meter's badge: name and a pip for each level (battle/hype_view.lua)."""
    css = """        body { font-family: @font@; color: @text@; width: 100%; height: 100%; pointer-events: none; }
        div { display: block; position: absolute; }
        img { display: block; position: absolute; }
        /* laid over the screen's right top corner (battle/hype_view.lua); the backing runs off both edges */
        #badge { left: 0px; top: 0px; width: 446px; height: 170px; transform-origin: 100% 0%; }
        .ink { image-color: @base@f2; }
        /* the backing and the pips stand still: only the name moves */
        #hback { left: 0px; top: 0px; width: 446px; height: 170px; }
        #hpips { left: 0px; top: 0px; width: 446px; height: 170px; }
        #htrack { left: 206px; top: 112px; width: 216px; height: 8px; background-color: @shade@; }
        #hfill { left: 0px; top: 0px; width: 0px; height: 8px; }
        #hflame { left: 36px; top: -82px; width: 420px; height: 172px; }
        #hname { left: 0px; top: 22px; width: 422px; text-align: right; font-size: 52px; font-effect: outline(4px @shade@);
            white-space: nowrap; }
        /* each letter is moved on its own (battle/hype_names.lua) */
        #hname span { display: inline-block; transform-origin: 50% 60%; }
        #hname span.gap { width: 16px; height: 1px; }
        .hrow { left: 0px; top: 22px; width: 422px; text-align: right; font-size: 40px; font-effect: outline(3px @shade@);
            color: @dim@; white-space: nowrap; }
"""
    pips = "".join(img("diamond", 204 + 28 * i, 86, 24, 24, ident="hp%d" % (i + 1)) for i in range(LEVELS))
    body, colors = classed('<div id="hback">' + img("shard", 16, -30, 560, 170, P["steel"])
                           + img("shard", 44, -46, 540, 174, cls="ink") + tex("shard", 44, -46, 540, 174) + "</div>"
                           # the flames lie behind the words (hype_view.lua, ui_fire_pixel_shader.hlsl)
                           + '<img id="hflame" src="img/rtx_fire.png"/>'
                           # the run of BORING which presses down on its name
                           + "".join('<div class="hrow" id="hrow%d"></div>' % k for k in range(1, 5))
                           + '<div id="hname"></div><div id="hpips">' + pips + "</div>"
                           + '<div id="htrack"><div id="hfill"></div></div>')
    sheet = fill(css) + colors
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


# action points are blue diamonds in every chapter (battle/ui.lua has the same)
AP_BLUE = "#4fb0ff"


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
        /* the mouse takes the commands only (scripts/mouse.lua) */
        .item { pointer-events: auto; }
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

        /* enemy cards */
        #enemies { width: 560px; height: 420px; }
        .card { display: none; width: 560px; height: 128px; left: 0px; }
        .ename { left: 76px; top: 10px; font-size: 38px; }
        .etag { left: 420px; top: 20px; font-size: 18px; color: @dim@; }
        .ehpnum { left: 406px; top: 58px; width: 110px; text-align: right; font-size: 24px; line-height: 24px; }
        .track { background-color: @raise@; }
        .elag, .ehp { left: 0px; top: 0px; height: 18px; }
        .elag { background-color: @dim@; }
        .ehp { background-color: @rose@; }
        .ebrk { left: 0px; top: 0px; height: 8px; background-color: @amber@; }
        .broken { display: none; left: 300px; top: 92px; width: 190px; height: 34px; }
        .broken .t { left: 0px; top: -2px; width: 190px; text-align: center; font-size: 28px; color: @base@; }

        /* player */
        #player { width: 700px; height: 280px; }
        #pname { left: 62px; top: 50px; font-size: 44px; color: @text@; }
        #plevel { left: 66px; top: 36px; font-size: 16px; color: @dim@; }
        #php { left: 290px; top: 14px; font-size: 100px; font-effect: outline(4px @shade@); }
        #pmax { left: 468px; top: 82px; font-size: 30px; color: @dim@; }
        #ptrack { left: 62px; top: 132px; width: 460px; height: 24px; }
        #plag, #phpbar { left: 0px; top: 0px; height: 24px; }
        #plag { background-color: @dim@; }
        #phpbar { background-color: @text@; }
        #aplabel { left: 62px; top: 176px; font-size: 40px; color: @sand@; }

        /* command menu */
        /* it bursts out of the fighter: battle/ui.lua places every piece on screen */
        #menu, #apring { left: 0px; top: 0px; width: 0px; height: 0px; }
        .item { display: none; width: 480px; height: 70px; left: 0px; top: 0px; transform-origin: 0% 50%; }
        .link { display: none; left: 0px; top: 0px; width: 256px; height: 64px; transform-origin: 0% 50%; }
        #mchain { left: 0px; top: 0px; width: 192px; height: 40px; transform-origin: 0% 50%; }
        .orbit, .halo { display: none; left: 0px; top: 0px; width: 46px; height: 46px; }
        .halo { width: 100px; height: 100px; }
        #mglint { display: none; left: 0px; top: 0px; width: 64px; height: 64px; }
        .label { left: 74px; top: 10px; font-size: 38px; }
        .cost { left: 340px; top: 20px; width: 100px; text-align: right; font-size: 22px; }
        /* the chosen command's description, inside its own banner */
        .idesc { display: none; left: 70px; top: 58px; width: 350px; font-size: 20px; line-height: 24px; color: @base@; }
        #marker { width: 80px; height: 80px; }

        /* timing: shards flying out of the enemy, placed on screen by battle/ui.lua */

        /* floating numbers */
        .dmg { display: none; width: 360px; height: 150px; }
        .dnum { left: 0px; top: 24px; width: 360px; text-align: center; font-size: 84px; font-effect: outline(5px @shade@); }
        .dtag { left: 0px; top: 0px; width: 360px; text-align: center; font-size: 30px; font-effect: outline(3px @shade@); }

        /* banners */
        #splash, #result { width: 1600px; height: 900px; }
        #turn { width: 700px; height: 130px; }
        #turnmain { left: 60px; top: 14px; font-size: 68px; color: @text@; }
        #turnsub { left: 66px; top: 96px; font-size: 18px; color: @text@; font-effect: outline(2px @shade@); }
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

    a('<div id="enemies" class="group">')
    for i in (1, 2, 3):
        a('<div class="card" id="e%d">' % i)
        a(img("jag", 14, 8, 540, 116, P["steel"], ident="e%dback" % i))
        a(img("shard_l", 0, 0, 548, 112, cls="ink"))
        a(tex("shard_l", 0, 0, 548, 112))
        a(motif(180, 8, 340, 96, P["sand"] + "20"))
        a(img("diamond", 14, 14, 50, 50, P["rose"]))
        a(img("diamond", 27, 27, 24, 24, cls="ink"))
        a('<div class="t big ename" id="e%dname"></div><div class="t mono etag" id="e%dtag"></div>' % (i, i))
        a('<div class="track" style="left:40px;top:62px;width:370px;height:18px;">'
          '<div class="elag" id="e%dlag"></div><div class="ehp" id="e%dhp"></div></div>' % (i, i))
        a('<div class="t mono ehpnum" id="e%dnum"></div>' % i)
        a('<div class="track" style="left:36px;top:86px;width:260px;height:8px;"><div class="ebrk" id="e%dbrk"></div></div>' % i)
        a('<div class="broken" id="e%dbroken">%s<div class="t big">BROKEN</div></div>' % (
            i, img("shard", 0, 0, 190, 34, P["amber"])))
        a('</div>')
    a('</div>')

    a('<div id="player" class="group">')
    a(img("jag", 0, 30, 600, 210, P["sand"], ident="pback"))
    a(img("shard", 8, 22, 580, 200, cls="ink"))
    a(tex("shard", 8, 22, 580, 200))
    a(motif(230, 34, 320, 174, P["sand"] + "24"))
    a('<div class="t mono" id="plevel">// OPERATOR</div><div class="t big" id="pname"></div>'
      '<div class="t big" id="php"></div><div class="t head" id="pmax"></div>')
    a('<div class="track" id="ptrack"><div id="plag"></div><div id="phpbar"></div></div>')
    a('<div class="t big" id="aplabel">AP</div>')
    for i in range(1, 9):
        a(img("diamond", 126 + (i - 1) * 50, 174, 46, 46, AP_BLUE, ident="ap%d" % i))
    for i in range(1, 9):
        a(img("dot", 126 + (i - 1) * 50, 174, 46, 46, P["text"], ident="apd%d" % i))
    a('</div>')

    a('<div id="menu" class="group">')
    for i in range(1, 8):
        a(img("wedge", 0, 0, 256, 64, P["base"], cls="link", ident="lk%d" % i))
    a('<img id="mchain" src="img/chain_iron.png"/>')
    a(img("glint", 0, 0, 64, 64, P["text"], ident="mglint"))
    for i in range(1, 8):
        a('<div class="item" id="m%d" hit="cmd:%d">' % (i, i))
        a(img("shard", 10, 8, 480, 70, P["shade"], ident="m%dshadow" % i))
        a(img("shard", 0, 0, 480, 70, P["base"], ident="m%dbg" % i))
        a(img("shard_tex", 0, 0, 480, 70, P["text"], ident="m%dtex" % i))
        a(img("diamond", 28, 17, 34, 34, P["steel"], ident="m%dico" % i))
        a('<div class="t big label" id="m%dlabel"></div><div class="t mono cost" id="m%dcost"></div>'
          '<div class="head idesc" id="m%ddesc"></div></div>' % (i, i, i))
    a('</div>')

    a('<div id="apring" class="group">')
    for i in range(1, 9):
        a(img("dot", 0, 0, 46, 46, P["text"], cls="orbit", ident="od%d" % i))
    for i in range(1, 9):
        a(img("glow", 0, 0, 100, 100, AP_BLUE, cls="halo", ident="h%d" % i))
    for i in range(1, 9):
        a(img("diamond", 0, 0, 46, 46, AP_BLUE, cls="orbit", ident="o%d" % i))
    a('</div>')

    for i in range(1, 13):
        a('<div class="dmg group" id="d%d">%s<div class="t big dnum" id="d%dnum"></div>'
          '<div class="t big dtag" id="d%dtag"></div></div>' % (
              i, img("jag", 60, 40, 240, 90, P["base"] + "c0", ident="d%dbg" % i), i, i))

    a('<div id="turn" class="group">')
    a(img("shard", -30, 18, 660, 112, cls="ink"))
    a(tex("shard", -30, 18, 660, 112))
    a(img("shard", -60, 4, 660, 100, P["steel"], ident="turnbg"))
    a(img("chain", 0, 122, 512, 24, P["sand"]))
    a('<div class="t big" id="turnmain"></div><div class="t mono" id="turnsub"></div></div>')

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

        /* what enemies shout: scraps cut out and pasted together, which ui/scraps.lua places beside whoever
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
