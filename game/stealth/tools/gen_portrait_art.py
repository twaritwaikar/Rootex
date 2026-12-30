"""Draws the placeholder dialogue portraits into ui/portraits, as torn paper collages like the opening.

Run from anywhere: python game/stealth/tools/gen_portrait_art.py (standard library only, a couple of
minutes). Names of pictures to draw only those; --sheet <file> also writes them all side by side.
ui/portraits.lua says which speaker gets which picture and where it goes.

The player faces right and everyone else left, towards each other. Heads are drawn to match the models
the game shows (CHARACTERS.md); the art itself is original, drawn from the outlines below.
"""
import math
import multiprocessing
import os
import random
import struct
import sys
import zlib

import gen_opening_art
from gen_opening_art import (AMBER, BONE, ICE, INK, PLUM, ROSE, SAND, STEEL, WINE, Canvas, ellipse, line,
                             mirror)

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "ui", "portraits")
W, H, CX = 600, 720, 300


def sym(half):
    return mirror(half, CX)


def sides(points):
    """The polygon and its mirror image."""
    return [[(CX + x, y) for x, y in points], [(CX - x, y) for x, y in points]]


def at(points, dx=0, dy=0):
    return [(x + dx, y + dy) for x, y in points]


def backing(c, paper, dot, stripe):
    """The scrap each bust is pasted on: a torn leaf, a strip of accent paper across it and a chain."""
    sheet = [(70, 120), (250, 66), (540, 104), (566, 420), (532, 740), (64, 740), (36, 380)]
    c.cut([sheet], paper, edge=BONE, border=6, rough=5.0, gradient=INK, dots=(13, 0.05, 0.40), dot_color=dot)
    c.cut([[(30, 452), (572, 318), (576, 376), (34, 512)]], stripe, border=0, rough=3.0, shadow=False,
          dots=(9, 0.0, 0.30), dot_color=INK)
    for i in range(9):
        x, y = 62 + i * 60, 150 - i * 4 + (i % 2) * 6
        ring = ellipse(x, y, 34, 15 if i % 2 == 0 else 7, 30)
        hole = ellipse(x, y, 22, 6 if i % 2 == 0 else 1, 30)
        c.flat([ring + ring[:1] + (hole + hole[:1])[::-1]], STEEL, alpha=0.8)


def glow(c, x, y, rx, ry, color, strength=0.16):
    for k in (1.0, 0.7, 0.45):
        c.flat([ellipse(x, y, rx * k, ry * k, 32)], color, alpha=strength, texture=0)


def slit_eye(c, x, y, w, color, side, core=BONE):
    """An angry almond; side is -1 for the eye on the picture's left, +1 for the right."""
    glow(c, x, y, w * 1.9, w * 1.1, color, 0.12)
    c.flat([[(x - side * w, y + 4), (x, y - 5), (x + side * w * 1.1, y - 11), (x + side * w * 0.5, y + 7),
             (x - side * w * 0.3, y + 9)]], color, texture=0)
    c.flat([ellipse(x, y + 1, 3.4, 4.2, 10)], core, texture=0)


def you():
    """The player: a young vampire trainee under a deep hood, gold piping and a red sash."""
    c = Canvas(W, H, "you")
    backing(c, (74, 56, 62), PLUM, (132, 104, 74))
    cloth, shade = (46, 34, 58), (20, 14, 28)
    gold = (196, 158, 82)
    # dagger hilt over the far shoulder
    c.cut([line(112, 560, 152, 356, 24)], (70, 46, 36), border=4)
    c.cut([line(108, 408, 196, 426, 16), ellipse(156, 344, 19, 19, 14)], gold, border=3)
    hood = [(300, 74), (382, 96), (444, 170), (466, 268), (448, 366), (492, 440), (400, 470), (300, 488),
            (200, 470), (112, 448), (150, 366), (138, 262), (166, 166), (224, 98)]
    c.cut([sym([(0, 420), (96, 446), (214, 520), (262, 740), (0, 740)])], cloth, edge=SAND, border=5,
          gradient=shade, dots=(11, 0.0, 0.3), dot_color=INK)
    c.cut([hood], cloth, edge=SAND, border=5, gradient=(30, 20, 40), dots=(12, 0.34, 0.05), dot_color=INK)
    opening = [(316, 132), (384, 172), (412, 258), (398, 352), (356, 426), (312, 446), (262, 422), (222, 350),
               (210, 256), (244, 170)]
    c.cut([opening], (12, 8, 18), edge=gold, border=7, rough=1.2, shadow=False)
    face = [(314, 178), (368, 208), (388, 272), (378, 338), (346, 388), (316, 406), (284, 392), (250, 342),
            (238, 272), (256, 210)]
    c.cut([face], (226, 196, 180), border=0, shadow=False, rough=0.6, gradient=(150, 112, 118),
          dots=(8, 0.0, 0.2), dot_color=(150, 90, 100))
    # fringe falling across the brow
    c.cut([[(248, 196), (316, 164), (378, 196), (394, 264), (362, 232), (356, 276), (326, 228), (292, 262),
            (286, 226), (252, 280), (240, 240)]], (34, 18, 30), edge=ROSE, border=2, rough=1.2)
    c.flat([line(262, 280, 304, 290, 8), line(374, 278, 336, 290, 8)], (50, 26, 38), texture=0)
    for x, side in ((282, -1), (354, 1)):
        c.flat([[(x - 19, 305), (x - side * 2, 297), (x + 19, 303), (x + 8, 314), (x - 9, 314)]], BONE, texture=0)
        c.flat([ellipse(x + 5, 306, 8, 8, 14)], (176, 34, 56), texture=0)
        c.flat([ellipse(x + 5, 306, 3.4, 4, 10)], INK, texture=0)
        c.flat([ellipse(x + 8, 303, 2.2, 2.2, 8)], BONE, texture=0)
        c.flat([line(x - side * 21, 306, x, 295, 5), line(x, 295, x + side * 22, 299, 5)], INK, texture=0)
    c.flat([[(322, 318), (334, 350), (316, 353)]], (166, 118, 116), texture=0)
    c.flat([[(292, 370), (311, 365), (319, 369), (328, 365), (348, 369), (322, 383)]], (130, 40, 60), texture=0)
    c.flat([[(303, 371), (310, 371), (306, 381)], [(332, 371), (338, 371), (336, 380)]], BONE, texture=0)
    # collar and the red sash
    c.cut([[(196, 470), (300, 520), (404, 470), (452, 510), (300, 606), (148, 510)]], shade, edge=gold, border=5)
    c.cut([[(402, 500), (474, 530), (250, 740), (150, 740)]], (150, 34, 48), edge=(196, 70, 80), border=3,
          dots=(7, 0.0, 0.3), dot_color=WINE)
    c.flat([line(214, 560, 190, 740, 7), line(392, 560, 420, 740, 7)], gold, alpha=0.8)
    c.cut([ellipse(300, 566, 22, 22, 6)], gold, border=3)
    return c


def ysolde():
    """Black horned headdress, green eyes and two more on the brow, veins of wine light."""
    c = Canvas(W, H, "ysolde")
    backing(c, (44, 78, 66), (16, 40, 36), (112, 30, 66))
    black, edge = (26, 20, 32), (150, 132, 158)
    vein = (214, 52, 120)
    # shoulders with their spikes
    c.cut(sides([(62, 500), (160, 470), (236, 392), (228, 500), (286, 484), (250, 560), (252, 640), (96, 610)]),
          black, edge=edge, border=4, gradient=INK, dots=(10, 0.0, 0.3), dot_color=PLUM)
    c.cut([sym([(0, 430), (58, 452), (112, 540), (96, 640), (134, 740), (0, 740)])], black, edge=edge, border=4)
    neck = sym([(0, 330), (44, 340), (40, 440), (88, 520), (0, 640)])
    c.cut([neck], (86, 70, 96), border=3, gradient=(34, 24, 44), dots=(8, 0.0, 0.3), dot_color=INK)
    for side in (-1, 1):
        points = [(0, 612), (8, 540), (28, 500), (18, 452), (32, 404), (24, 372)]
        for (x0, y0), (x1, y1) in zip(points, points[1:]):
            c.flat([line(CX + side * x0, y0, CX + side * x1, y1, 7)], vein, texture=0)
        for x0, y0, x1, y1 in ((28, 500, 62, 478), (18, 452, 4, 420), (8, 540, 48, 546), (62, 478, 70, 448)):
            c.flat([line(CX + side * x0, y0, CX + side * x1, y1, 4)], vein, texture=0)
    # the crown: a tall spike, long horns sweeping out, small ones below
    c.cut(sides([(46, 196), (112, 186), (158, 146), (176, 72), (210, 166), (176, 236), (108, 262), (56, 258)]),
          black, edge=edge, border=4, dots=(9, 0.0, 0.24), dot_color=PLUM)
    c.cut(sides([(42, 168), (70, 130), (78, 76), (100, 140), (84, 196)]), black, edge=edge, border=3)
    c.cut([[(262, 196), (272, 110), (312, 20), (306, 100), (338, 194)]], black, edge=edge, border=4)
    c.cut([sym([(0, 138), (60, 168), (86, 226), (78, 290), (58, 300), (0, 250)])], (34, 26, 42), edge=edge,
          border=3, dots=(8, 0.2, 0.0), dot_color=INK)
    face = at(sym([(0, 228), (58, 240), (66, 298), (48, 356), (18, 392), (0, 398)]), -8)
    c.cut([face], (108, 92, 122), border=3, gradient=(46, 34, 60), dots=(7, 0.0, 0.3), dot_color=INK)
    c.cut([at(sym([(0, 214), (62, 232), (72, 274), (40, 258), (14, 262), (0, 286)]), -8)], black, border=2,
          shadow=False)
    c.cut([ellipse(292, 204, 34, 40, 28)], (44, 34, 54), edge=edge, border=3)
    for x in (281, 303):
        slit_eye(c, x, 212, 8, (110, 240, 160), -1 if x < 292 else 1)
    for x, side in ((264, -1), (320, 1)):
        slit_eye(c, x, 298, 21, (90, 232, 140), side)
    c.flat([line(286, 320, 280, 344, 4)], (60, 46, 72), texture=0)
    c.flat([[(264, 362), (284, 356), (292, 360), (300, 356), (318, 362), (292, 372)]], (60, 16, 40), texture=0)
    # brooch at the breast
    c.cut([sym([(0, 556), (46, 578), (26, 622), (0, 636)])], black, edge=edge, border=3)
    for x in (286, 314):
        glow(c, x, 588, 14, 10, (90, 232, 140))
        c.flat([ellipse(x, 588, 6, 5, 10)], (150, 245, 180), texture=0)
    return c


def tamsin():
    """The old friend on sentry: dark red hood, pointed ears, cold blue eyes, harness straps."""
    c = Canvas(W, H, "tamsin")
    backing(c, (48, 84, 100), (16, 36, 52), (110, 36, 44))
    skin, hood = (58, 72, 88), (96, 26, 36)
    edge = (150, 190, 205)
    c.cut([sym([(0, 408), (102, 414), (210, 486), (238, 580), (192, 600), (208, 740), (0, 740)])], (32, 30, 42),
          edge=edge, border=5, gradient=INK, dots=(11, 0.0, 0.3), dot_color=(30, 60, 80))
    # ears
    c.cut(sides([(76, 268), (172, 176), (148, 272), (104, 330), (78, 322)]), skin, edge=edge, border=3,
          gradient=(30, 34, 48), dots=(7, 0.0, 0.3), dot_color=INK)
    c.cut(sides([(92, 272), (150, 210), (128, 268), (96, 302)]), (36, 40, 54), border=0, shadow=False)
    c.cut([[(292, 98), (366, 122), (416, 204), (424, 300), (398, 392), (434, 452), (330, 438), (192, 450),
            (188, 370), (176, 286), (190, 192), (232, 124)]], hood, edge=(214, 100, 96), border=4,
          gradient=(40, 8, 18), dots=(10, 0.28, 0.0), dot_color=INK)
    face = [(280, 170), (340, 192), (366, 260), (358, 338), (324, 396), (282, 416), (240, 390), (212, 330),
            (206, 254), (228, 192)]
    c.cut([face], skin, border=4, edge=(14, 8, 14), gradient=(28, 34, 50), dots=(8, 0.0, 0.3), dot_color=INK,
          shadow=False)
    c.flat([[(208, 238), (248, 244), (282, 270), (318, 244), (364, 240), (356, 282), (282, 292), (214, 280)]],
           (18, 20, 30), rough=1.2)
    for x, side in ((244, -1), (320, 1)):
        slit_eye(c, x, 274, 23, (64, 214, 238), side)
    c.flat([line(282, 282, 272, 326, 5), line(272, 326, 290, 330, 5)], (20, 22, 34), texture=0)
    # a muzzle cloth and fangs
    c.flat([[(240, 356), (262, 346), (282, 352), (302, 346), (330, 356), (306, 374), (262, 374)]], (16, 10, 18))
    c.flat([[(252, 355), (262, 353), (257, 374)], [(304, 353), (314, 355), (309, 374)]], BONE, texture=0)
    # the hood's lip over the brow, a cowl round the neck
    c.cut([[(204, 250), (222, 168), (282, 126), (348, 158), (378, 250), (340, 204), (282, 186), (228, 208)]],
          hood, edge=(214, 100, 96), border=2, gradient=(60, 12, 24))
    c.cut([[(190, 420), (282, 470), (404, 418), (392, 468), (296, 566), (200, 470)]], hood, edge=(214, 100, 96),
          border=4, gradient=(44, 8, 18), dots=(8, 0.0, 0.3), dot_color=INK)
    strap = (112, 80, 58)
    c.cut([line(452, 480, 168, 740, 40)], strap, edge=SAND, border=3)
    c.cut([line(130, 540, 320, 740, 26)], (84, 60, 46), edge=SAND, border=2)
    for x, y in ((402, 526), (306, 614), (214, 698)):
        ring = ellipse(x, y, 25, 25, 24)
        hole = ellipse(x, y, 13, 13, 24)
        c.cut([ring + ring[:1] + (hole + hole[:1])[::-1]], (170, 176, 188), border=2, rough=0.6)
    return c


def balthazar():
    """Swept grey hair, one dark horn, half a face turned to scale, a skull on the shoulder."""
    c = Canvas(W, H, "balthazar_portrait")
    backing(c, (118, 34, 52), (56, 10, 28), (150, 112, 62))
    iron, dark = (132, 126, 130), (58, 52, 62)
    hair, skin = (190, 184, 182), (182, 138, 118)
    # the blade of the collar behind the head
    c.cut([[(396, 440), (416, 270), (546, 96), (510, 280), (494, 446)]], dark, edge=iron, border=4,
          gradient=(30, 26, 36), dots=(9, 0.0, 0.3), dot_color=INK)
    c.cut([[(286, 100), (362, 116), (412, 190), (420, 300), (452, 420), (392, 396), (394, 470), (340, 420),
            (210, 400), (184, 260), (212, 160)]], hair, edge=BONE, border=3, gradient=(96, 90, 100),
          dots=(8, 0.0, 0.25), dot_color=(70, 62, 76))
    c.cut([sym([(0, 420), (112, 440), (206, 516), (214, 740), (0, 740)])], dark, edge=iron, border=5,
          gradient=INK, dots=(11, 0.0, 0.3), dot_color=WINE)
    # bare chest and stitched leather
    c.cut([[(252, 390), (330, 390), (338, 450), (392, 486), (334, 690), (292, 740), (252, 690), (190, 486),
            (246, 450)]], skin, border=3, gradient=(96, 60, 62), dots=(8, 0.0, 0.3), dot_color=(90, 40, 48))
    c.flat([line(292, 520, 292, 690, 4), line(222, 506, 286, 536, 5), line(362, 506, 298, 536, 5)],
           (100, 60, 58), texture=0)
    for x0, x1 in ((188, 262), (396, 322)):
        c.cut([[(x0, 470), (x1, 560), (x1 + (30 if x0 < CX else -30), 740), (x0 - (30 if x0 < CX else -30), 740)]],
              (82, 52, 44), edge=SAND, border=3)
    face = [(280, 170), (338, 190), (358, 262), (346, 340), (310, 402), (280, 414), (246, 396), (214, 332),
            (208, 252), (230, 192)]
    c.cut([face], skin, border=3, edge=(40, 20, 26), gradient=(112, 74, 76), dots=(8, 0.0, 0.26),
          dot_color=(90, 40, 52))
    # the other half of the face
    c.cut([[(286, 172), (340, 192), (358, 262), (346, 340), (310, 402), (284, 412), (296, 350), (282, 312),
            (296, 250), (280, 214)]], (70, 54, 74), border=0, shadow=False, rough=1.6, dots=(10, 0.36, 0.2),
          dot_color=(30, 20, 40))
    c.flat([line(220, 262, 268, 278, 9), line(344, 262, 298, 278, 9)], (36, 22, 30), texture=0)
    c.flat([[(226, 288), (246, 281), (268, 290), (248, 297)]], BONE, texture=0)
    c.flat([ellipse(250, 289, 6, 6.5, 12)], (52, 26, 20), texture=0)
    slit_eye(c, 320, 290, 20, (240, 52, 40), 1, core=(255, 190, 120))
    c.flat([line(278, 288, 270, 336, 5), line(270, 336, 290, 340, 5)], (100, 62, 66), texture=0)
    c.flat([line(250, 368, 280, 362, 7), line(280, 362, 316, 366, 7)], (86, 34, 44), texture=0)
    # hair swept back from the brow, and the horn through it
    c.cut([[(206, 258), (214, 160), (282, 108), (356, 134), (392, 216), (388, 300), (356, 222), (316, 186),
            (278, 196), (240, 190), (220, 214)]], hair, edge=BONE, border=3, gradient=(150, 144, 148))
    for a, b, d in ((232, 170, 120), (268, 186, 124), (306, 182, 146), (338, 204, 190)):
        c.flat([line(a, b, a + 36, d, 4)], (110, 104, 114), alpha=0.8, texture=0)
    c.cut([[(286, 200), (306, 128), (356, 40), (348, 122), (330, 196)]], (58, 44, 66), edge=(150, 130, 160),
          border=3, dots=(7, 0.3, 0.0), dot_color=INK)
    # pauldrons: plates on his right, a horned skull on his left
    for k in range(3):
        c.cut([[(214 - k * 14, 440 + k * 34), (96 - k * 12, 466 + k * 44), (84 - k * 8, 536 + k * 44),
                (214 - k * 14, 490 + k * 40)]], iron, edge=BONE, border=3, gradient=dark)
    c.cut([[(370, 436), (480, 420), (556, 480), (560, 590), (470, 616), (388, 540)]], iron, edge=BONE, border=4,
          gradient=dark, dots=(9, 0.0, 0.3), dot_color=INK)
    c.cut([[(526, 484), (588, 420), (566, 524)]], (200, 190, 168), border=3)
    c.cut([ellipse(474, 498, 48, 44, 26), [(448, 526), (500, 526), (490, 566), (458, 566)]], (212, 202, 180),
          border=3, gradient=(130, 116, 108))
    for x in (456, 494):
        c.flat([ellipse(x, 500, 13, 12, 14)], INK, texture=0)
    c.flat([[(475, 514), (468, 532), (482, 532)], line(462, 548, 488, 548, 3)], INK, texture=0)
    return c


def mail(c, color):
    """Shoulders and tabard of the castle guards."""
    c.cut([sym([(0, 420), (116, 438), (214, 520), (220, 740), (0, 740)])], (92, 98, 116), edge=BONE, border=5,
          gradient=(44, 46, 62), dots=(9, 0.28, 0.28), dot_color=(40, 40, 56))
    c.cut([sym([(0, 470), (96, 456), (118, 600), (104, 740), (0, 740)])], color, border=4, edge=SAND,
          gradient=(52, 14, 24), dots=(10, 0.0, 0.28), dot_color=INK)
    c.cut([sym([(0, 560), (52, 566), (48, 630), (0, 668)])], (184, 180, 166), border=3)
    c.flat([line(300, 572, 300, 656, 12), line(258, 596, 342, 596, 12)], color)
    c.cut(sides([(104, 436), (192, 452), (244, 526), (232, 578), (142, 540), (102, 480)]), (158, 150, 138),
          edge=BONE, border=4, gradient=(82, 76, 76), dots=(8, 0.0, 0.3), dot_color=INK)
    for side in (-1, 1):
        for x, y in ((142, 468), (188, 488), (218, 532)):
            c.flat([ellipse(CX + side * x, y, 6, 6, 10)], (230, 222, 204), texture=0)


def great_helm(c, steel, low, eye):
    """The flat-topped helm of the castle guards, its eyes in the slit."""
    helm = [(208, 148), (222, 124), (282, 112), (360, 122), (382, 146), (398, 402), (366, 442), (282, 458),
            (214, 440), (190, 402)]
    c.cut([helm], steel, edge=BONE, border=4, rough=1.4, gradient=low, dots=(8, 0.0, 0.3), dot_color=(50, 46, 56))
    c.flat([ellipse(295, 134, 86, 17, 32)], low, alpha=0.7)
    for i in range(9):
        c.flat([ellipse(218 + i * 19, 168 + (i % 9 in (0, 8)) * -4, 4.5, 4.5, 8)], (232, 226, 210), texture=0)
    # the cross of the face plate and its openings
    brass = (150, 134, 106)
    c.cut([[(262, 196), (300, 196), (296, 438), (268, 440)], [(192, 244), (392, 240), (391, 268), (193, 272)]],
          brass, border=2, rough=0.8, shadow=False, gradient=(88, 76, 68))
    for x0, x1 in ((206, 262), (302, 372)):
        c.flat([[(x0, 272), (x1, 270), (x1 - 3, 304), (x0 + 4, 306)]], INK, rough=0.6)
    c.flat([line(281, 318, 281, 420, 11)], INK, texture=0)
    for x, side in ((236, -1), (336, 1)):
        slit_eye(c, x, 289, 17, eye, side)
    for x in (322, 342, 362):
        for y in (356, 384):
            c.flat([ellipse(x, y, 4.5, 6, 8)], INK, texture=0)


def apprentice():
    """A castle guard's kit on someone not long in it."""
    c = Canvas(W, H, "apprentice")
    backing(c, (86, 98, 128), (32, 36, 62), (110, 40, 44))
    c.cut([line(470, 180, 486, 740, 22)], (110, 80, 54), border=4)
    c.cut([[(470, 36), (500, 122), (470, 196), (440, 122)]], (206, 212, 224), border=4, gradient=(120, 126, 146))
    mail(c, (134, 40, 48))
    great_helm(c, (188, 182, 168), (104, 98, 98), (120, 190, 240))
    return c


def caster():
    """The same kit under a violet cowl, with words of power rising from a staff."""
    c = Canvas(W, H, "caster")
    backing(c, (76, 48, 108), (32, 16, 56), (150, 110, 60))
    violet, edge = (70, 40, 104), (170, 130, 224)
    light = (196, 150, 255)
    mail(c, violet)
    c.cut([[(290, 66), (382, 100), (436, 192), (446, 320), (470, 448), (388, 420), (290, 470), (200, 424),
            (130, 450), (148, 318), (158, 190), (204, 102)]], violet, edge=edge, border=4, gradient=(24, 12, 40),
          dots=(11, 0.28, 0.0), dot_color=INK)
    great_helm(c, (140, 132, 150), (66, 58, 84), (206, 140, 255))
    c.cut([[(190, 190), (224, 112), (290, 84), (366, 110), (400, 190), (352, 140), (290, 128), (230, 142)]],
          violet, edge=edge, border=2, gradient=(40, 20, 62))
    c.cut([line(96, 236, 132, 740, 20)], (112, 82, 52), edge=SAND, border=3)
    glow(c, 92, 204, 78, 78, light, 0.2)
    c.cut([[(92, 150), (128, 204), (92, 258), (56, 204)]], light, edge=BONE, border=3, gradient=(90, 50, 160))
    for x, y, s in ((150, 116, 1.0), (460, 150, 1.3), (476, 290, 0.8), (86, 350, 0.8)):
        for x0, y0, x1, y1 in ((-14, -18, 0, 18), (0, 18, 14, -18), (-12, 0, 12, 0)):
            c.flat([line(x + x0 * s, y + y0 * s, x + x1 * s, y + y1 * s, 5 * s)], light, texture=0)
    return c


def warden():
    """The paladin: black plate, a closed helm, brass trim."""
    c = Canvas(W, H, "warden")
    backing(c, (126, 96, 76), (60, 40, 40), (118, 30, 46))
    black, low = (62, 58, 70), (22, 20, 28)
    brass, edge = (176, 134, 76), (196, 188, 178)
    c.cut([sym([(0, 420), (126, 420), (232, 500), (220, 740), (0, 740)])], black, edge=edge, border=5,
          gradient=low, dots=(11, 0.0, 0.3), dot_color=INK)
    for k in (2, 1, 0):
        c.cut(sides([(92 + k * 10, 400 + k * 44), (210 + k * 12, 410 + k * 48), (262 + k * 6, 486 + k * 52),
                     (232 + k * 4, 516 + k * 52), (118 + k * 8, 462 + k * 46)]), (84, 78, 92), edge=edge,
              border=3, gradient=low, dots=(9, 0.0, 0.25), dot_color=INK)
    c.cut([sym([(0, 500), (104, 476), (112, 590), (58, 690), (0, 720)])], black, edge=brass, border=4,
          gradient=low)
    c.flat([line(196, 486, 300, 570, 9), line(404, 486, 300, 570, 9), line(300, 570, 300, 700, 7)], brass)
    for x in (196, 404):
        c.cut([ellipse(x, 492, 23, 23, 20)], brass, border=3, gradient=(100, 70, 44))
    helm = [(228, 122), (286, 100), (350, 118), (376, 162), (382, 370), (400, 420), (348, 432), (288, 462),
            (232, 428), (198, 408), (206, 168)]
    c.cut([helm], (90, 84, 100), edge=edge, border=4, rough=1.2, gradient=(30, 27, 38), dots=(8, 0.0, 0.3),
          dot_color=INK)
    c.cut([[(214, 176), (370, 170), (372, 202), (214, 208)]], brass, border=2, rough=0.6, shadow=False,
          gradient=(104, 72, 44))
    c.cut([[(266, 102), (292, 96), (288, 438), (270, 436)]], brass, border=2, rough=0.6, shadow=False,
          gradient=(90, 62, 40))
    c.flat([[(210, 256), (268, 260), (268, 286), (214, 280)], [(288, 260), (370, 252), (366, 278), (288, 286)],
            line(278, 280, 278, 400, 13)], (4, 3, 6), rough=0.5)
    for x, side in ((242, -1), (328, 1)):
        slit_eye(c, x, 271, 13, AMBER, side)
    for x in (318, 338, 358):
        for y in (336, 362, 388):
            c.flat([ellipse(x, y, 3.5, 5, 8)], (6, 4, 8), texture=0)
    return c


def waking_ward():
    """The beast which keeps the ward stone: a tall horn, a muzzle of fangs, runes."""
    c = Canvas(W, H, "waking_ward")
    backing(c, (146, 98, 46), (70, 30, 24), (86, 30, 46))
    hide, low = (102, 108, 90), (34, 36, 34)
    edge = (190, 196, 160)
    # the red growth on one shoulder
    c.cut([[(400, 470), (452, 350), (462, 420), (516, 286), (510, 398), (572, 340), (548, 470), (520, 560),
            (430, 560)]], (138, 38, 38), edge=(220, 116, 90), border=4, gradient=(54, 12, 20), dots=(9, 0.0, 0.3),
          dot_color=INK)
    c.cut([sym([(0, 300), (86, 330), (150, 404), (248, 476), (262, 600), (226, 740), (0, 740)])], hide,
          edge=edge, border=5, gradient=low, dots=(12, 0.0, 0.36), dot_color=INK)
    c.cut(sides([(14, 560), (110, 524), (188, 560), (130, 616), (22, 622)]), (84, 90, 76), border=0,
          shadow=False, gradient=low)
    horn = (206, 194, 160)
    # spines, small horns, the great horn
    c.cut([[(340, 200), (388, 128), (392, 210), (442, 190), (408, 274), (452, 292), (376, 330)]], (58, 62, 54),
          edge=edge, border=3)
    c.cut([[(218, 232), (146, 190), (124, 130), (178, 168), (246, 188)]], horn, border=3, gradient=(110, 92, 74),
          dots=(7, 0.0, 0.3), dot_color=INK)
    c.cut([[(264, 200), (262, 120), (292, 58), (366, 14), (330, 80), (322, 150), (332, 206)]], horn, border=4,
          gradient=(104, 86, 70), dots=(7, 0.0, 0.34), dot_color=INK)
    head = [(256, 182), (338, 188), (390, 262), (372, 352), (318, 392), (282, 470), (214, 492), (160, 448),
            (168, 388), (206, 332), (210, 236)]
    c.cut([head], (132, 134, 112), edge=edge, border=4, gradient=(56, 58, 50), dots=(9, 0.0, 0.34), dot_color=INK)
    c.flat([[(206, 250), (262, 272), (276, 254), (350, 232), (338, 286), (278, 300), (214, 292)]], (38, 40, 36),
           rough=1.2)
    for x, side in ((236, -1), (310, 1)):
        slit_eye(c, x, 278, 20, AMBER, side)
    # open maw
    maw = [(170, 408), (228, 396), (292, 372), (318, 392), (284, 450), (222, 478), (178, 448)]
    c.cut([maw], (54, 8, 18), border=0, shadow=False, rough=0.8)
    for i in range(6):
        x = 182 + i * 23
        c.flat([[(x - 8, 406 - i * 4), (x + 10, 402 - i * 4), (x + 1, 432 - i * 3 + (i in (1, 4)) * 14)]], BONE,
               texture=0)
    for i in range(5):
        x = 196 + i * 21
        c.flat([[(x - 7, 462 - i * 5), (x + 8, 456 - i * 5), (x, 436 - i * 5 - (i in (0, 3)) * 12)]], BONE,
               texture=0)
    for x in (182, 208):
        c.flat([[(x - 8, 366), (x + 7, 362), (x + 2, 378)]], (20, 12, 14), texture=0)
    # runes of the ward
    for x, y in ((104, 280), (92, 390), (118, 512)):
        glow(c, x, y, 44, 48, AMBER, 0.12)
        for x0, y0, x1, y1 in ((0, -28, 0, 28), (0, -28, 20, -8), (20, -8, 0, 8), (0, 8, -18, 24)):
            c.flat([line(x + x0, y + y0, x + x1, y + y1, 7)], (255, 206, 110), texture=0)
    return c


PORTRAITS = {"you": you, "ysolde": ysolde, "tamsin": tamsin, "balthazar": balthazar, "apprentice": apprentice,
             "warden": warden, "caster": caster, "waking_ward": waking_ward}


def draw(name):
    c = PORTRAITS[name]()
    c.save(os.path.relpath(os.path.join(OUT, name), gen_opening_art.OUT))
    print("drew", name)
    return name




def pixels(path):
    """The rows of an 8 bit RGBA png written by Canvas.save (no filtering)."""
    data = open(path, "rb").read()
    packed, offset = b"", 8
    while offset < len(data):
        size = struct.unpack(">I", data[offset:offset + 4])[0]
        if data[offset + 4:offset + 8] == b"IDAT":
            packed += data[offset + 8:offset + 8 + size]
        offset += size + 12
    raw = zlib.decompress(packed)
    return [raw[y * (W * 4 + 1) + 1:(y + 1) * (W * 4 + 1)] for y in range(H)]


def sheet(path, columns=4, ground=(28, 24, 32)):
    """All the portraits side by side on a dark ground, to look them over."""
    rows = (len(PORTRAITS) + columns - 1) // columns
    pictures = [pixels(os.path.join(OUT, name + ".png")) for name in PORTRAITS]
    out = bytearray()
    for row in range(rows):
        for y in range(H):
            out.append(0)
            for column in range(columns):
                i = row * columns + column
                if i >= len(pictures):
                    out += bytes(ground) * W
                    continue
                line_ = pictures[i][y]
                for x in range(0, W * 4, 4):
                    a = line_[x + 3] / 255
                    out += bytes(int(line_[x + k] * a + ground[k] * (1 - a)) for k in range(3))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W * columns, H * rows, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(bytes(out), 6)) + chunk(b"IEND", b""))


def main(args):
    os.makedirs(OUT, exist_ok=True)
    contact = None
    if "--sheet" in args:
        i = args.index("--sheet")
        contact = args[i + 1]
        del args[i:i + 2]
    with multiprocessing.Pool() as pool:
        pool.map(draw, args or list(PORTRAITS))
    if contact:
        sheet(contact)
        print("sheet", contact)


if __name__ == "__main__":
    main(sys.argv[1:])
