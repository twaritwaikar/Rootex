"""Writes battle.rml and hud.rml with the colours of palette.lua.

Run from anywhere: python game/stealth/ui/build.py (standard library only).
"""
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


BATTLE_CSS = """        body { font-family: @font@; font-size: 22px; color: @text@; width: 100%; height: 100%; }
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
        #desc { width: 500px; height: 92px; left: 0px; top: 0px; transform-origin: 0% 0%; }
        #desctext { left: 34px; top: 16px; width: 440px; font-size: 20px; line-height: 26px; }
        #marker { width: 80px; height: 80px; }

        /* what plays over the first-person hand (battle/hand.lua), placed by battle/ui.lua */
        #handfx { width: 0px; height: 0px; }
        .fx { display: none; left: 0px; top: 0px; }

        /* timing: shards flying out of the enemy, placed on screen by battle/ui.lua */
        #timing { width: 0px; height: 0px; }
        .lane { left: 0px; top: 0px; }
        #trail { width: 256px; height: 64px; transform-origin: 0% 50%; }
        #tname { left: 0px; top: 0px; width: 600px; text-align: center; font-size: 76px; font-effect: outline(5px @shade@); }
        #tkey { left: 0px; top: 0px; width: 140px; text-align: center; font-size: 60px; font-effect: outline(4px @shade@); }
        #tnow { left: 0px; top: 0px; width: 600px; text-align: center; font-size: 68px; color: @amber@; font-effect: outline(5px @shade@); }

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
        #s1, #s2, #s3 { top: 330px; font-size: 190px; }
        #s1 { color: @steel@; }
        #s2 { color: @rose@; }
        #s3 { color: @text@; font-effect: outline(8px @shade@); }
        #r1, #r2, #r3 { top: 250px; font-size: 230px; }
        #r1 { color: @steel@; }
        #r2 { color: @rose@; }
        #r3 { color: @text@; font-effect: outline(9px @shade@); }
        #rmotif.caught { decorator: image(img/motif_bars.png); }
        #rsubbox { left: 330px; top: 566px; width: 940px; height: 74px; }
        #rsubbg { left: 0px; top: 0px; width: 940px; height: 74px; }
        #rsub { left: 0px; top: 16px; width: 940px; text-align: center; font-size: 36px; color: @text@; }
"""


def battle():
    o = []
    a = o.append
    a('<rml>\n<head>\n    <title>Battle UI</title>')
    a(fill('    <script>\n        rmlui:LoadFontFace("@font_file@")\n    </script>\n    <style>'))
    a(fill(BATTLE_CSS) + chapter_css())
    a('    </style>\n</head>\n<body id="battle-ui">')
    a('<img id="vig" src="img/vignette.png"/><img id="hurtvig" src="img/vignette.png"/><div id="dim"></div>')

    # gen_combat_art.py's effects over the hand; drawn before the player's box, which stays on top
    a('<div id="handfx" class="group">')
    a(img("hand_glow", 0, 0, 128, 128, P["amber"], cls="fx", ident="fxglow"))
    a(img("hand_ring", 0, 0, 256, 256, P["amber"], cls="fx", ident="fxring"))
    for i in range(1, 9):
        a(img("hand_mote", 0, 0, 64, 64, P["text"], cls="fx", ident="fxmote%d" % i))
        a(img("hand_thorn", 0, 0, 64, 64, P["rose"], cls="fx", ident="fxthorn%d" % i))
        a(img("fang", 0, 0, 64, 64, P["text"], cls="fx", ident="fxfang%d" % i))
    a(img("hand_sigil", 0, 0, 128, 128, P["amber"], cls="fx", ident="fxsigil"))
    a(img("hand_crack", 0, 0, 384, 384, P["text"], cls="fx", ident="fxcrack"))
    a('</div>')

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
        a(img("diamond", 126 + (i - 1) * 50, 174, 46, 46, P["raise"], ident="ap%d" % i))
    a('</div>')

    a('<div id="menu" class="group">')
    for i in range(1, 8):
        a(img("wedge", 0, 0, 256, 64, P["base"], cls="link", ident="lk%d" % i))
    a('<img id="mchain" src="img/chain_iron.png"/>')
    a(img("glint", 0, 0, 64, 64, P["text"], ident="mglint"))
    for i in range(1, 8):
        a('<div class="item" id="m%d">' % i)
        a(img("shard", 10, 8, 480, 70, P["shade"], ident="m%dshadow" % i))
        a(img("shard", 0, 0, 480, 70, P["base"], ident="m%dbg" % i))
        a(tex("shard", 0, 0, 480, 70))
        a(img("diamond", 28, 17, 34, 34, P["steel"], ident="m%dico" % i))
        a('<div class="t big label" id="m%dlabel"></div><div class="t mono cost" id="m%dcost"></div></div>' % (i, i))
    a('<div id="desc">%s%s<div id="desctext" class="head"></div></div>' % (
        img("shard_l", 8, 6, 500, 90, P["steel"]), img("shard_l", 0, 0, 500, 90, cls="ink") + tex("shard_l", 0, 0, 500, 90)))
    a('</div>')

    a('<div id="apring" class="group">')
    for i in range(1, 9):
        a(img("dot", 0, 0, 46, 46, P["text"], cls="orbit", ident="od%d" % i))
    for i in range(1, 9):
        a(img("glow", 0, 0, 100, 100, P["sand"], cls="halo", ident="h%d" % i))
    for i in range(1, 9):
        a(img("diamond", 0, 0, 46, 46, P["sand"], cls="orbit", ident="o%d" % i))
    a('</div>')

    a('<div id="timing" class="group">')
    a(img("wedge", 0, 0, 256, 64, P["shade"], cls="lane", ident="trail"))

    def shard(name, size, layers):
        for part, src, colour in layers:
            a(img(src, 0, 0, size, size, colour, cls="lane", ident=name + part))

    # hits still to come, waiting behind the enemy
    for i in range(1, 5):
        shard("tpip%d" % i, 60, [("", "fang", P["rose"])])
    # marks along the flight, and where the window opens
    for i in range(1, 4):
        shard("tread%d" % i, 150, [("", "fang_gate", P["steel"])])
    shard("twin", 150, [("", "fang_gate", P["sand"])])
    a(img("burst", 0, 0, 300, 300, P["amber"] + "c0", cls="lane", ident="tburst"))
    shard("tgate", 150, [("shadow", "fang", P["shade"] + "b0"), ("", "fang_gate", P["text"])])
    # the shards themselves, the next one on top
    for i in (3, 2, 1):
        shard("tfang%d" % i, 150, [("edge", "fang", P["text"]), ("", "fang", P["rose"]), ("core", "fang_core", P["base"])])
    a('<div class="t big lane" id="tkey"></div><div class="t big lane" id="tname"></div>'
      '<div class="t big lane" id="tnow">NOW!</div></div>')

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

    for i, c in enumerate(("base", "rose", "base", "steel", "base"), 1):
        a('<img id="w%d" src="img/band.png" style="display:none;left:0px;top:0px;image-color:%s;"/>' % (i, P[c]))
    a('<div id="flash"></div>')
    a('</body>\n</rml>\n')
    return "\n".join(o)


HUD = """<rml>
<head>
    <title>Raid HUD</title>
    <script>
        rmlui:LoadFontFace("@font_file@")
    </script>
    <style>
        body { font-family: @font@; font-size: 22px; color: @text@; width: 100%; height: 100%; }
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

        #topleft { position: absolute; left: 0px; top: 14px; width: 400px; height: 190px; }
        #backmag { left: -20px; top: 12px; width: 390px; height: 168px; image-color: @steel@; transform: rotate(-3.5deg); }
        #backink, #backtex { left: -10px; top: 6px; width: 380px; height: 164px; transform: rotate(-3deg); }
        #backtex { image-color: @text@; }
        #meters { position: absolute; left: 32px; top: 14px; width: 300px; }
        #status { font-family: @font@; font-size: 46px; font-effect: outline(2px @shade@); line-height: 40px; }
        #alertlabel, #vislabel { font-family: @font@; font-size: 16px; line-height: 16px; color: @dim@; }
        .bar { width: 290px; height: 12px; margin: 2px 0px 7px 0px; background-color: @raise@; }
        #visfill, #alertfill { display: block; height: 12px; width: 0%; }
        #visfill { background-color: @sand@; }
        #alertfill { background-color: @rose@; }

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

        /* what enemies shout, typed out (scripts/barks.lua) */
        #bark {
            display: none; position: absolute; left: 28%; width: 40%; top: 17%; padding: 16px 30px 10px 30px;
            border-left-width: 12px; border-left-color: @rose@; transform: rotate(-1.4deg);
        }
        #barkname {
            position: absolute; left: 12px; top: -26px; padding: 0px 18px;
            font-family: @font@; font-size: 26px; color: @base@; background-color: @rose@;
            transform: rotate(-2.5deg);
        }
        #barkline { position: relative; font-size: 27px; }
        /* in a fight: up between the hint and the enemy's card, clear of the dodge ring */
        body.battle #bark { left: 35%; width: 24%; top: 4%; }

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
        #dialogue { bottom: 7%; display: none; transform: rotate(-1deg); }
        #speaker {
            position: absolute; left: 22px; top: -52px; padding: 2px 30px;
            font-family: @font@; font-size: 40px; color: @text@; background-color: @rose@;
            transform: rotate(-2deg);
        }
        #line { position: relative; margin-top: 6px; margin-bottom: 18px; font-size: 26px; }
        .choice {
            position: relative; margin: 6px 0px; padding: 7px 18px; font-size: 22px; color: @text@;
            background-color: @raise@; border-left-width: 8px; border-left-color: @amber@;
        }
        #advance { right: 14px; bottom: 8px; width: 34px; height: 34px; image-color: @amber@;
            animation: 0.8s sine-in-out infinite alternate nudge; }
        @keyframes nudge { from { transform: translateY(-3px); } to { transform: translateY(2px); } }

        /* the player's own lines: name plate on the right, in the calm accent */
        #dialogue.hero { border-left-color: @sand@; border-right-color: @sand@; }
        #dialogue.hero #speaker { left: auto; right: 22px; background-color: @sand@; color: @base@; }

        /* GAME sets these on #dialogue when the text advances / somebody else starts talking */
        @keyframes line-in { from { opacity: 0.1; transform: translateX(34px); } to { opacity: 1; transform: translateX(0px); } }
        #dialogue.line-change #line { animation: 0.22s cubic-out line-in; }
        @keyframes plate-left {
            from { transform: translateX(-90px) rotate(-2deg) scale(1.45); background-color: @text@; }
            to { transform: translateX(0px) rotate(-2deg) scale(1.0); background-color: @rose@; } }
        @keyframes plate-right {
            from { transform: translateX(90px) rotate(-2deg) scale(1.45); background-color: @text@; }
            to { transform: translateX(0px) rotate(-2deg) scale(1.0); background-color: @sand@; } }
        @keyframes chain-run { from { transform: translateX(-48px); image-color: @amber@; } to { transform: translateX(0px); image-color: @steel@; } }
        #dialogue.speaker-change #speaker { animation: 0.34s back-out plate-left; }
        #dialogue.hero.speaker-change #speaker { animation: 0.34s back-out plate-right; }
        #dialogue.speaker-change #chain { animation: 0.4s cubic-out chain-run; }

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
    <div id="topleft">
        <img id="backmag" src="img/jag.png"/>
        <img id="backink" class="ink" src="img/shard_l.png"/>
        <img id="backtex" src="img/shard_l_tex.png"/>
        <div id="meters">
            <div id="status">Hidden</div>
            <div id="vislabel">// VISIBILITY</div>
            <div class="bar"><div id="visfill"></div></div>
            <div id="alertlabel">// ALERT</div>
            <div class="bar"><div id="alertfill"></div></div>
        </div>
    </div>
    <div id="objective" class="solid"></div>
    <div id="hint" class="solid">WASD move - Shift run - Mouse look - E shadow strike - Esc mouse - R restart</div>
    <div id="prompt"></div>
    <div id="bark" class="solid">
        <div id="barkname"></div>
        <div id="barkline"></div>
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
        <p class="continue">&gt;&gt; Press Enter or Space - 1 to 4 picks a chapter</p>
    </div>
    <div id="dialogue" class="panel solid">
        <div class="motif"></div>
        <div class="grain"></div>
        <div class="chain" id="chain"></div>
        <div id="speaker"></div>
        <div id="line"></div>
        <div id="choice1" class="choice"></div>
        <div id="choice2" class="choice"></div>
        <div id="continue" class="continue"></div>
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
        <p class="continue">Press Enter to play again from the first chapter</p>
    </div>
</body>
</rml>
"""


def main():
    hud = fill(HUD).replace("\n@chapters\n", "\n" + chapter_css() + "\n")
    for name, text in (("battle.rml", battle()), ("hud.rml", hud)):
        with open(os.path.join(HERE, name), "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
    print("wrote battle.rml and hud.rml with %d level variants" % len(CHAPTERS))


if __name__ == "__main__":
    main()
