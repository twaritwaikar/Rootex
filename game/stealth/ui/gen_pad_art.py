"""Writes ui/img/pad_*.png and mouse_left.png: the glyphs of the game pad's buttons and of the left mouse
button, shown in prompts and on the notes of rhythm combat (scripts/input.lua). Drawn here from circles and strokes: a light shape with dark marks.

Run from anywhere: python game/stealth/ui/gen_pad_art.py (standard library only).
"""
import math

from gen_art import png

SIZE, SUB = 64, 3
LIGHT, DARK, DIM = (240, 234, 222), (20, 17, 22), (118, 112, 108)
AMBER = (222, 158, 62)

# Letters as strokes in a box from -1 to 1
LETTERS = {
    "A": [((-0.75, 1), (0, -1)), ((0, -1), (0.75, 1)), ((-0.45, 0.35), (0.45, 0.35))],
    "B": [((-0.6, -1), (-0.6, 1)), ((-0.6, -1), (0.35, -1)), ((0.35, -1), (0.6, -0.55)), ((0.6, -0.55), (0.3, 0)),
          ((-0.6, 0), (0.3, 0)), ((0.3, 0), (0.7, 0.5)), ((0.7, 0.5), (0.4, 1)), ((0.4, 1), (-0.6, 1))],
    "X": [((-0.7, -1), (0.7, 1)), ((0.7, -1), (-0.7, 1))],
    "Y": [((-0.7, -1), (0, 0)), ((0.7, -1), (0, 0)), ((0, 0), (0, 1))],
    "L": [((-0.55, -1), (-0.55, 1)), ((-0.55, 1), (0.6, 1))],
    "R": [((-0.6, -1), (-0.6, 1)), ((-0.6, -1), (0.35, -1)), ((0.35, -1), (0.65, -0.5)), ((0.65, -0.5), (0.35, 0.05)),
          ((-0.6, 0.05), (0.35, 0.05)), ((0, 0.05), (0.65, 1))],
    "S": [((0.6, -0.8), (0.2, -1)), ((0.2, -1), (-0.3, -1)), ((-0.3, -1), (-0.65, -0.55)),
          ((-0.65, -0.55), (-0.3, -0.1)), ((-0.3, -0.1), (0.35, 0.1)), ((0.35, 0.1), (0.65, 0.55)),
          ((0.65, 0.55), (0.3, 1)), ((0.3, 1), (-0.25, 1)), ((-0.25, 1), (-0.6, 0.8))],
    "T": [((-0.7, -1), (0.7, -1)), ((0, -1), (0, 1))],
}


def segment(px, py, a, b):
    ax, ay, bx, by = a[0], a[1], b[0], b[1]
    dx, dy = bx - ax, by - ay
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - ax - t * dx, py - ay - t * dy)


def strokes(text, cx, cy, half_w, half_h, width):
    """A test of whether a point is on the letters of `text`, side by side round (cx, cy)."""
    lines = []
    step = half_w * 2.6
    for i, letter in enumerate(text):
        x = cx + (i - (len(text) - 1) / 2) * step
        for a, b in LETTERS[letter]:
            lines.append(((x + a[0] * half_w, cy + a[1] * half_h), (x + b[0] * half_w, cy + b[1] * half_h)))
    return lambda px, py: any(segment(px, py, a, b) <= width / 2 for a, b in lines)


def glyph(name, width, layers):
    """layers: (inside(x, y), colour), the later over the earlier."""
    alpha, colors = [], []
    for y in range(SIZE):
        for x in range(width):
            total, hits = [0, 0, 0], 0
            for j in range(SUB):
                for i in range(SUB):
                    px, py = x + (i + 0.5) / SUB, y + (j + 0.5) / SUB
                    color = None
                    for inside, ink in layers:
                        if inside(px, py):
                            color = ink
                    if color:
                        hits += 1
                        total = [a + b for a, b in zip(total, color)]
            alpha.append(hits / (SUB * SUB))
            colors.append(tuple(int(c / hits) for c in total) if hits else DARK)
    png(name, width, SIZE, alpha, colors)


def circle(cx, cy, r):
    return lambda x, y: math.hypot(x - cx, y - cy) <= r


def rounded(x0, y0, x1, y1, r):
    return lambda x, y: math.hypot(x - max(x0 + r, min(x1 - r, x)), y - max(y0 + r, min(y1 - r, y))) <= r


def cross(grow):
    arm = 10 + grow
    reach = 29 + grow
    upright = rounded(32 - arm, 32 - reach, 32 + arm, 32 + reach, 4)
    across = rounded(32 - reach, 32 - arm, 32 + reach, 32 + arm, 4)
    return lambda x, y: upright(x, y) or across(x, y)


def main():
    body, inner = rounded(4, 2, 44, 62, 20), rounded(7, 5, 41, 59, 17)
    button = lambda x, y: inner(x, y) and x <= 22.5 and y <= 27
    seam = lambda x, y: inner(x, y) and (22.5 < x < 25.5 and y <= 30 or 27 < y <= 30)
    glyph("mouse_left", 48, [(body, DARK), (inner, LIGHT), (button, AMBER), (seam, DARK)])

    for letter in "ABXY":
        glyph("pad_" + letter.lower(), SIZE, [
            (circle(32, 32, 31), DARK), (circle(32, 32, 28), LIGHT), (strokes(letter, 32, 32, 10.5, 13, 7), DARK)])

    arms = {"up": (22, 3, 42, 26), "down": (22, 38, 42, 61), "left": (3, 22, 26, 42), "right": (38, 22, 61, 42)}
    for direction, box in arms.items():
        glyph("pad_" + direction, SIZE, [
            (cross(3), DARK), (cross(0), DIM), (rounded(*box, 4), AMBER)])

    for name, text in (("lb", "LB"), ("rb", "RB"), ("lt", "LT"), ("rt", "RT")):
        glyph("pad_" + name, 96, [
            (rounded(2, 8, 94, 56, 16), DARK), (rounded(5, 11, 91, 53, 13), LIGHT),
            (strokes(text, 48, 32, 10, 12, 6), DARK)])

    for name, letter in (("ls", "L"), ("rs", "R")):
        glyph("pad_" + name, SIZE, [
            (circle(32, 32, 31), DARK), (circle(32, 32, 29), LIGHT), (circle(32, 32, 23), DARK),
            (circle(32, 32, 19), LIGHT), (strokes(letter, 32, 32, 8, 10, 6), DARK)])

    lines = lambda x, y: 18 <= x <= 46 and any(abs(y - at) <= 3 for at in (22, 32, 42))
    glyph("pad_start", SIZE, [(circle(32, 32, 31), DARK), (circle(32, 32, 28), LIGHT), (lines, DARK)])


if __name__ == "__main__":
    main()
