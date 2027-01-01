"""Draws the lesson pictures: a light and a dark SVG of each, in the app's asset catalog.

python3 curriculum/make_pictures.py            write every picture
python3 curriculum/make_pictures.py --check    only compare the files with this script

Each function marked @picture is the source of one picture, on a canvas 500 points wide. Edit it, then run the script. Colors are named by
their role, so the two versions can't drift apart. The ways of drawing that CoreSVG ignored in a test (markers, shifted text, font weights)
aren't used: arrowheads are triangles, and letters are outlines from picture_glyphs.json. --glyphs MEDIUM.ttf BOLD.ttf makes that file again.
"""
import json
import math
import struct
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
CATALOG = HERE.parent / "ios/Dendrite/Assets.xcassets/Lessons"
GLYPHS = HERE / "picture_glyphs.json"
CHARACTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 .,:;()[]/+?=×−–½αµ′’-"
WIDTH = 500
SMALLEST = 15
# Light, dark. `accent` is the only color. `ink` to `soft` are neutrals, from Theme.swift where it has them.
COLORS = dict(ink=("#193F36", "#EAF1EC"), quiet=("#597067", "#A9BDB3"), accent=("#AD5229", "#F2A474"), tint=("#F5E4CD", "#553A27"),
              deep=("#A9B8AB", "#5B7267"), mid=("#C9D2C6", "#41544B"), soft=("#E8EDE6", "#293A33"), paper=("#FFFEFA", "#14201C"))
PICTURES = {}


def picture(height):
    def add(draw):
        PICTURES[draw.__name__] = (height, draw)
        return draw
    return add


# Letters

def font_outlines(path):
    """Each of CHARACTERS as [width, SVG path] in font units with y downward. Reads only what a static TrueType font needs."""
    data = Path(path).read_bytes()
    tables = {data[i:i + 4].decode(): struct.unpack(">II", data[i + 8:i + 16]) for i in range(12, 12 + 16 * struct.unpack(">H", data[4:6])[0], 16)}
    u16 = lambda at: struct.unpack(">H", data[at:at + 2])[0]
    i16 = lambda at: struct.unpack(">h", data[at:at + 2])[0]
    head, hhea, hmtx, loca, glyf, cmap = (tables[t][0] for t in ("head", "hhea", "hmtx", "loca", "glyf", "cmap"))
    long_offsets, metrics = u16(head + 50), u16(hhea + 34)

    def glyph_ids():
        for i in range(u16(cmap + 2)):
            table = cmap + struct.unpack(">I", data[cmap + 8 + 8 * i:cmap + 12 + 8 * i])[0]
            if u16(table) != 4:
                continue
            n, found = u16(table + 6), {}
            for s in range(0, n, 2):
                end, start, delta = u16(table + 14 + s), u16(table + 16 + n + s), u16(table + 16 + 2 * n + s)
                at = table + 16 + 3 * n + s
                for code in range(start, end + 1):
                    glyph = u16(at + u16(at) + 2 * (code - start)) if u16(at) else code
                    found[code] = (glyph + delta) & 0xFFFF if glyph or not u16(at) else 0
            return found

    def contours(glyph):
        at = lambda g: struct.unpack(">I", data[loca + 4 * g:loca + 4 * g + 4])[0] if long_offsets else 2 * u16(loca + 2 * g)
        p = glyf + at(glyph)
        if at(glyph) == at(glyph + 1):
            return []
        count, p = i16(p), p + 10
        if count < 0:
            out, more = [], True
            while more:
                flags, part = u16(p), u16(p + 2)
                assert flags & 2 and not flags & 0xC8, "only parts that are moved, not scaled"
                dx, dy = (i16(p + 4), i16(p + 6)) if flags & 1 else struct.unpack(">bb", data[p + 4:p + 6])
                p, more = p + (8 if flags & 1 else 6), flags & 32
                out += [[(x + dx, y + dy, on) for x, y, on in c] for c in contours(part)]
            return out
        ends = [u16(p + 2 * i) for i in range(count)]
        p += 2 * count + 2 + u16(p + 2 * count)
        flags = []
        while len(flags) <= ends[-1]:
            flags += [data[p]] * (1 + (data[p + 1] if data[p] & 8 else 0))
            p += 2 if data[p] & 8 else 1
        axes = []
        for short, same in ((2, 16), (4, 32)):
            value, axis = 0, []
            for f in flags:
                if f & short:
                    value, p = value + (data[p] if f & same else -data[p]), p + 1
                elif not f & same:
                    value, p = value + i16(p), p + 2
                axis.append(value)
            axes.append(axis)
        points = [(x, y, f & 1) for x, y, f in zip(*axes, flags)]
        return [points[a:b + 1] for a, b in zip([0] + [e + 1 for e in ends], ends)]

    ids, out = glyph_ids(), {}
    for character in CHARACTERS:
        glyph, d = ids[ord(character)], ""
        for c in contours(glyph):
            first = next(i for i, p in enumerate(c) if p[2])
            c = c[first:] + c[:first + 1]
            d += f"M{c[0][0]} {-c[0][1]}"
            for before, p, after in zip(c, c[1:], c[2:] + [c[0]]):
                if p[2]:
                    d += f"L{p[0]} {-p[1]}" if before[2] else ""
                else:
                    end = after if after[2] else ((p[0] + after[0]) / 2, (p[1] + after[1]) / 2)
                    d += f"Q{p[0]} {-p[1]} {end[0]:g} {-end[1]:g}"
            d += "Z"
        out[character] = [u16(hmtx + 4 * min(glyph, metrics - 1)), d]
    return {"units": u16(head + 18), "glyphs": out}


FONTS = json.loads(GLYPHS.read_text(encoding="utf-8")) if GLYPHS.exists() else {}


def runs(text):
    """"CO_2", "O^-" and "PO_3^{2−}" as (letters, level). A hyphen after ^ or _ becomes a minus."""
    out, i = [], 0
    while i < len(text):
        level = {"_": -1, "^": 1}.get(text[i], 0)
        if level:
            end = text.index("}", i) if text[i + 1] == "{" else i + 1
            letters = text[i + 2:end] if text[i + 1] == "{" else text[i + 1]
            letters, i = letters.replace("-", "−"), end + 1
        else:
            letters, i = text[i], i + 1
        out.append((letters, level))
    return out


def layout(text, size, bold=False):
    """[(character, x, y, size)] from a baseline at 0, 0, and the whole width."""
    font, x, out = FONTS["bold" if bold else "medium"], 0, []
    for letters, level in runs(text):
        scale = size * 0.8 if level else size
        for c in letters:
            out.append((c, x, {-1: 0.22, 0: 0, 1: -0.36}[level] * size, scale))
            x += font["glyphs"][c][0] * scale / font["units"]
    return out, x


def number(x):
    return f"{x:.1f}".rstrip("0").rstrip(".").replace("-0", "0") if abs(x) < 0.05 else f"{x:.1f}".rstrip("0").rstrip(".")


def transformed(d, scale, dx, dy, turn):
    c, s = math.cos(math.radians(turn)), math.sin(math.radians(turn))
    out, pair, token = [], [], ""
    for ch in d + " ":
        if ch in "MLQZ " or (ch == "-" and token):
            if token:
                pair.append(float(token))
                token = ""
            if len(pair) == 2:
                x, y = pair[0] * scale, pair[1] * scale
                out.append(f"{number(x * c - y * s + dx)} {number(x * s + y * c + dy)} ")
                pair = []
            if ch in "MLQZ":
                out.append(ch)
            elif ch == "-":
                token = ch
        else:
            token += ch
    return "".join(out).replace(" Z", "Z").replace(" L", "L").replace(" Q", "Q").strip()


# Drawing

class Canvas:
    def __init__(self, height):
        self.height, self.parts, self.boxes, self.ends = height, [], [], []

    def add(self, d, fill=None, stroke=None, width=2.5, dash=None):
        look = f'fill="{{{fill}}}"' if fill else 'fill="none"'
        if stroke:
            look += f' stroke="{{{stroke}}}" stroke-width="{width}" stroke-linecap="round" stroke-linejoin="round"'
            look += f' stroke-dasharray="{dash}"' if dash else ""
        self.parts.append(f'<path d="{d}" {look}/>')

    def line(self, *points, color="ink", width=2.5, dash=None, fill=None, close=False):
        d = "M" + "L".join(f"{number(x)} {number(y)}" for x, y in points)
        self.add(d + ("Z" if close else ""), fill, color, width, dash)

    def box(self, x, y, w, h, r=10, fill="soft", color="ink", width=2, dash=None):
        r = min(r, w / 2, h / 2)
        self.add(f"M{x + r} {y}H{x + w - r}A{r} {r} 0 0 1 {x + w} {y + r}V{y + h - r}A{r} {r} 0 0 1 {x + w - r} {y + h}H{x + r}"
                 f"A{r} {r} 0 0 1 {x} {y + h - r}V{y + r}A{r} {r} 0 0 1 {x + r} {y}Z", fill, color, width, dash)

    def dot(self, x, y, r, fill="ink", color=None, width=2, ry=None):
        ry = ry or r
        x0, x1 = number(x - r), number(x + r)
        self.add(f"M{x0} {number(y)}A{r} {ry} 0 1 1 {x1} {number(y)}A{r} {ry} 0 1 1 {x0} {number(y)}Z", fill, color, width)

    def text(self, x, y, text, size=19, color="ink", bold=False, at="middle", turn=0):
        """`y` is the middle of the capitals. `turn` is in degrees, about that point."""
        glyphs, width = layout(text, size, bold)
        assert min(s for *_, s in glyphs) >= SMALLEST, (text, size)
        left, base = {"middle": -width / 2, "start": 0, "end": -width}[at], size * 0.364
        c, s = math.cos(math.radians(turn)), math.sin(math.radians(turn))
        font = FONTS["bold" if bold else "medium"]
        d = "".join(transformed(font["glyphs"][ch][1], scale / font["units"], x + (left + gx) * c - (base + gy) * s,
                                y + (left + gx) * s + (base + gy) * c, turn) for ch, gx, gy, scale in glyphs)
        self.add(d, color)
        up, down = size * (0.62 if "^" in text else 0.4), size * (0.6 if "_" in text else 0.4)
        corners = [(x + a * c - b * s, y + a * s + b * c) for a in (left, left + width) for b in (-up, down)]
        self.boxes.append((min(p[0] for p in corners), min(p[1] for p in corners), max(p[0] for p in corners), max(p[1] for p in corners), text))

    def texts(self, x, y, *lines, size=19, gap=None, **more):
        for i, line in enumerate(lines):
            self.text(x, y + i * (gap or size * 1.2), line, size, **more)

    def head(self, x, y, angle, color, size):
        point = lambda along, side: (x - along * math.cos(angle) - side * math.sin(angle), y - along * math.sin(angle) + side * math.cos(angle))
        self.line((x, y), point(size, size * 0.5), point(size, -size * 0.5), color=color, width=1.5, fill=color, close=True)

    def arrow(self, *points, color="ink", width=2.5, dash=None, size=12, both=False):
        """Straight through two or more points."""
        ends = list(points)
        for near, far, index in ((points[-2], points[-1], -1),) + (((points[1], points[0], 0),) if both else ()):
            angle = math.atan2(far[1] - near[1], far[0] - near[0])
            self.head(*far, angle, color, size)
            ends[index] = (far[0] - size * 0.8 * math.cos(angle), far[1] - size * 0.8 * math.sin(angle))
        self.line(*ends, color=color, width=width, dash=dash)

    def curve(self, a, b, c, d, color="ink", width=2.5, dash=None, size=12, head=True):
        """A Bézier curve. The arrowhead's tip is exactly at `d`."""
        if head:
            angle = math.atan2(d[1] - c[1], d[0] - c[0])
            self.head(*d, angle, color, size)
            d = (d[0] - size * 0.8 * math.cos(angle), d[1] - size * 0.8 * math.sin(angle))
        self.add("M{} {}C{} {} {} {} {} {}".format(*(number(v) for p in (a, b, c, d) for v in p)), None, color, width, dash)

    def reversible(self, x0, x1, y, gap=12):
        self.arrow((x0, y - gap / 2), (x1, y - gap / 2))
        self.arrow((x1, y + gap / 2), (x0, y + gap / 2))

    def molecule(self, atoms, bonds, size=21):
        """`atoms`: name → (x, y, label, index of the letter that sits at x, y). An empty label is a bare corner.
        `bonds`: (from, to, order, options). `marked` bonds are thick, in the accent color. `inner` shifts the second line to one side."""
        boxes = {}
        for name, (x, y, *label) in atoms.items():
            if label and label[0]:
                text, index = label[0], label[1] if len(label) > 1 else 0
                glyphs, width = layout(text, size)
                letter, left = glyphs[index][0], glyphs[index][1]
                half = FONTS["medium"]["glyphs"][letter][0] * glyphs[index][3] / FONTS["medium"]["units"] / 2
                start = x - left - half
                self.text(start, y, text, size, at="start", color=label[2] if len(label) > 2 else "ink")
                up, down = (0.66 if "^" in text else 0.4) * size, (0.62 if "_" in text else 0.4) * size
                boxes[name] = (start - x - 4, -up - 4, start + width - x + 4, down + 4)
        for a, b, order, *more in bonds:
            more = more[0] if more else {}
            (x0, y0), (x1, y1) = atoms[a][:2], atoms[b][:2]
            length = math.hypot(x1 - x0, y1 - y0)
            ux, uy = (x1 - x0) / length, (y1 - y0) / length

            def trim(name, dx, dy):
                if name not in boxes:
                    return 0
                left, top, right, bottom = boxes[name]
                return min((right if dx > 0 else left) / dx if abs(dx) > 1e-6 else 1e9, (bottom if dy > 0 else top) / dy if abs(dy) > 1e-6 else 1e9)

            start, end = trim(a, ux, uy), length - trim(b, -ux, -uy)
            assert end - start > 6, (a, b, "the bond is too short to see")
            marked = more.get("marked")
            if marked:
                self.line((x0 + ux * (start + 8), y0 + uy * (start + 8)), (x0 + ux * (end - 8), y0 + uy * (end - 8)), color="tint", width=19)
            shifts = {1: [0], 2: [-3.2, 3.2] if "inner" not in more else [0, 7 * more["inner"]]}[order]
            for shift in shifts:
                cut = 7 if "inner" in more and shift else 0
                p, q = start + cut, end - cut
                self.line((x0 + ux * p - uy * shift, y0 + uy * p + ux * shift), (x0 + ux * q - uy * shift, y0 + uy * q + ux * shift),
                          color="accent" if marked else "ink", width=5 if marked else 2.5)

    def pair(self, x, y, across=True, color="accent"):
        for side in (-4.5, 4.5):
            self.dot(x + (side if across else 0), y + (0 if across else side), 2.8, color)

    def svg(self, dark):
        body = "\n".join(self.parts).format_map({name: pair[dark] for name, pair in COLORS.items()})
        return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{WIDTH}" height="{self.height}" viewBox="0 0 {WIDTH} {self.height}">\n{body}\n</svg>\n')


# The pictures

@picture(205)
def acid_derivatives_swap(c):
    def carbonyl(x, right, color="ink"):
        c.molecule({"C": (x, 105, "C"), "O": (x, 42, "O"), "R": (x - 43, 135, "R"), "Y": (x + 43, 135, right, 0, color)},
                   [("C", "O", 2), ("C", "R", 1), ("C", "Y", 1)])
    carbonyl(64, "Y")
    c.arrow((122, 105), (182, 105))
    c.text(150, 84, "Nu^-", color="accent", bold=True)
    c.text(150, 127, "arrives", 17, "quiet")
    c.molecule({"C": (248, 105, "C"), "O": (248, 42, "O^-"), "R": (200, 105, "R"), "Y": (296, 105, "Y"), "N": (248, 166, "Nu", 0, "accent")},
               [("C", "O", 1), ("C", "R", 1), ("C", "Y", 1), ("C", "N", 1)])
    c.arrow((316, 105), (378, 105))
    c.text(347, 84, "Y^-", bold=True)
    c.text(347, 127, "leaves", 17, "quiet")
    carbonyl(431, "Nu", "accent")


@picture(260)
def alcohols_three_bonds(c):
    marked = {"marked": True}
    c.molecule({"Ha": (25, 130, "H"), "C2": (110, 130, "C"), "Hb": (110, 42, "H"), "Hc": (110, 218, "H"), "C1": (215, 130, "C"),
                "Hd": (215, 42, "H"), "He": (215, 218, "H"), "O": (330, 130, "O"), "H": (440, 130, "H")},
               [("C2", "Ha", 1), ("C2", "Hb", 1), ("C2", "Hc", 1), ("C2", "C1", 1), ("C1", "Hd", 1, marked), ("C1", "He", 1, marked),
                ("C1", "O", 1, marked), ("O", "H", 1, marked)], 24)
    for x, y, name in ((278, 102, "C–O"), (388, 102, "O–H"), (252, 72, "C–H"), (252, 188, "C–H")):
        c.text(x, y, name, 19, "accent", True)


@picture(265)
def alcohols_two_ways_to_lose_hydrogen(c):
    marked = {"marked": True}
    c.molecule({"C": (122, 130, "C"), "O": (122, 68, "O"), "H": (176, 42, "H"), "Hc": (122, 192, "H"), "L": (52, 130, "H_3C", 2), "R": (192, 130, "CH_3")},
               [("C", "O", 1), ("O", "H", 1, marked), ("C", "Hc", 1, marked), ("C", "L", 1), ("C", "R", 1)])
    c.molecule({"C": (352, 130, "C"), "O": (352, 68, "O"), "H": (406, 42, "H"), "Hc": (352, 192, "H"), "L": (290, 130, "H_3C", 2),
                "R": (430, 130, "CH_2"), "Hd": (430, 192, "H")},
               [("C", "O", 1, marked), ("O", "H", 1), ("C", "Hc", 1), ("C", "L", 1), ("C", "R", 1), ("R", "Hd", 1, marked)])
    c.line((250, 25), (250, 245), color="mid", width=2)
    c.text(122, 240, "to C=O", 21, bold=True)
    c.text(375, 240, "to C=C", 21, bold=True)


@picture(225)
def aldehydes_and_ketones_attack(c):
    c.text(38, 92, "Nu^-", 21, "accent", True)
    c.pair(70, 94, across=False)
    c.molecule({"C": (185, 120, "C"), "O": (185, 48, "O"), "M": (135, 158, "H_3C", 2), "H": (235, 158, "H")},
               [("C", "O", 2), ("C", "M", 1), ("C", "H", 1)])
    c.curve((80, 92), (110, 72), (145, 82), (169, 110), "accent")
    c.curve((193, 86), (232, 88), (238, 56), (203, 48), "accent")
    c.arrow((272, 120), (325, 120))
    c.molecule({"C": (410, 120, "C"), "O": (410, 52, "O^-"), "N": (354, 120, "Nu", 1, "accent"), "H": (466, 120, "H"), "M": (410, 185, "CH_3")},
               [("C", "O", 1), ("C", "N", 1), ("C", "H", 1), ("C", "M", 1)])


@picture(320)
def aldehydes_and_ketones_enolate(c):
    c.dot(75, 112, 22, "tint", "accent")
    c.molecule({"A": (75, 112, "H_3C", 2), "C": (132, 80, "C"), "O": (132, 24, "O"), "H": (182, 112, "H")}, [("A", "C", 1), ("C", "O", 2), ("C", "H", 1)])
    c.text(75, 152, "α carbon", 19, "accent", True)
    c.arrow((225, 80), (320, 80))
    c.text(272, 58, "base takes H^+", 19)
    c.text(408, 80, "enolate", 21, bold=True)
    for x, first in ((130, True), (370, False)):
        c.molecule({"A": (x - 55, 272, "H_2C", 2), "C": (x, 240, "C"), "O": (x, 184, "O"), "H": (x + 50, 272, "H")},
                   [("A", "C", 1 if first else 2), ("C", "O", 2 if first else 1), ("C", "H", 1)])
        sign = (x - 55, 250) if first else (x + 21, 174)
        c.text(*sign, "−", 24, "accent", True)
    c.arrow((222, 240), (282, 240), both=True)


@picture(250)
def aldehydes_and_ketones_aldol(c):
    c.dot(150, 130, 22, "tint", "accent")
    c.dot(350, 110, 22, "tint", "accent")
    c.molecule({"A": (150, 130, "CH_2"), "C": (92, 98, "C"), "O": (92, 38, "O"), "H": (42, 130, "H")}, [("A", "C", 1), ("C", "O", 2), ("C", "H", 1)])
    c.molecule({"C": (350, 110, "C"), "O": (350, 40, "O"), "M": (408, 142, "CH_3"), "H": (350, 172, "H")}, [("C", "O", 2), ("C", "M", 1), ("C", "H", 1)])
    c.text(133, 102, "−", 24, "accent", True)
    c.pair(158, 104)
    c.curve((166, 96), (200, 55), (285, 60), (326, 98), "accent")
    c.curve((359, 76), (400, 78), (405, 46), (369, 40), "accent")
    c.texts(150, 200, "attacker:", "α carbon", bold=True)
    c.texts(350, 206, "target:", "C=O carbon", bold=True)


@picture(280)
def amino_acid_synthesis_four_places(c):
    for a, b in (((250, 140), (250, 50)), ((250, 140), (250, 230)), ((250, 140), (110, 140)), ((250, 140), (390, 140))):
        c.line(a, b, width=3)
    c.dot(250, 140, 46, "tint", "accent", 2.5)
    c.texts(250, 129, "α", "carbon", bold=True)
    for x, y, name in ((250, 35, "nitrogen"), (85, 140, "side chain"), (415, 140, "CO_2H"), (250, 245, "hydrogen")):
        c.box(x - 65, y - 25, 130, 50, fill="paper")
        c.text(x, y, name)


@picture(295)
def aromatic_heterocycles_pyridine(c):
    """Angles run around the ring from nitrogen. A positive sine is nearer to the viewer, so lower on the page."""
    spots = []
    for k in range(6):
        t = math.radians(60 * k)
        spots.append((215 + 125 * math.cos(t) + 34 * math.sin(t), 145 + 46 * math.sin(t)))

    def lobe(x, y, way):
        c.add("M{0} {1}C{2} {3} {4} {5} {0} {5}C{6} {5} {7} {3} {0} {1}Z".format(
            *(number(v) for v in (x, y + way * 9, x - 17, y + way * 38, x - 17, y + way * 72, x + 17, x + 17))), "soft", "ink", 2)
    c.line(*spots, fill="mid", close=True, width=3)
    for k in (4, 5, 3, 0, 2, 1):
        x, y = spots[k]
        lobe(x, y, -1)
        lobe(x, y, 1)
    c.line(*spots[:4], width=3)
    for k in (1, 2, 3, 4, 5):
        c.dot(*spots[k], 5, "ink")
    nx, ny = spots[0]
    c.add(f"M{number(nx + 10)} {ny}C{number(nx + 38)} {ny - 19} {number(nx + 78)} {ny - 19} {number(nx + 78)} {ny}"
          f"C{number(nx + 78)} {ny + 19} {number(nx + 38)} {ny + 19} {number(nx + 10)} {ny}Z", "tint", "accent", 2.5)
    c.pair(nx + 54, ny)
    c.dot(nx, ny, 13, "paper", "ink")
    c.text(nx, ny, "N", 19, bold=True)
    c.texts(432, 186, "lone pair,", "flat in the", "ring’s plane", color="accent")
    c.text(215, 276, "p orbitals, above and below the ring")


@picture(315)
def associative_learning_two_stages(c):
    def card(x, y, w, *lines, fill="soft"):
        c.box(x, y - 29, w, 58, fill=fill)
        c.texts(x + w / 2, y - (len(lines) - 1) * 11, *lines, gap=22)
    c.text(10, 18, "Stage 1", bold=True, at="start")
    card(10, 66, 115, "a bad fall")
    c.text(142, 66, "+", 24)
    card(160, 66, 115, "the ladder")
    c.arrow((283, 66), (328, 66))
    card(336, 66, 154, "fear of", "the ladder")
    c.text(10, 138, "Stage 2", bold=True, at="start")
    card(10, 186, 90, "fear")
    c.arrow((108, 186), (152, 186))
    card(160, 186, 168, "walking away", "from the ladder")
    c.arrow((336, 186), (382, 186))
    card(390, 186, 100, "relief", fill="tint")
    c.curve((440, 223), (440, 285), (244, 285), (244, 223), "accent", 3, size=14)
    c.text(342, 296, "more likely next time", color="accent", bold=True)


@picture(310)
def bioenergetics_hump(c):
    c.arrow((50, 275), (50, 20))
    c.arrow((50, 275), (485, 275))
    c.text(22, 148, "free energy", turn=-90)
    c.text(267, 297, "progress of the reaction")
    c.add("M70 165H135C185 165 200 62 250 62C300 62 320 235 370 235H465", None, "accent", 4)
    c.text(112, 143, "reactants")
    c.text(250, 40, "transition state")
    c.text(420, 213, "products")


def glucose(c, x, y, s, closed, numbers=True):
    """Seen from the side, as in a Haworth drawing of D-glucose. Hydrogens on carbon are left out."""
    at = lambda dx, dy: (x + dx * s, y + dy * s)
    atoms = {"C4": at(-72, 0), "C5": at(-38, -40), "C1": at(72, 0), "C2": at(38, 40), "C3": at(-38, 40), "O4": (*at(-72, 44), "OH"),
             "C6": (*at(-38, -86), "CH_2OH"), "O2": (*at(38, 84), "OH"), "O3": (*at(-38, 0), "OH")}
    bonds = [("C5", "C4", 1), ("C4", "C3", 1), ("C3", "C2", 1), ("C2", "C1", 1), ("C5", "C6", 1), ("C4", "O4", 1), ("C3", "O3", 1), ("C2", "O2", 1)]
    if closed:
        atoms |= {"O5": (*at(38, -40), "O", 0, "accent"), "O1": (*at(72, -46), "OH")}
        bonds += [("C5", "O5", 1), ("O5", "C1", 1), ("C1", "O1", 1)]
    else:
        atoms |= {"O5": (*at(14, -46), "OH", 0, "accent"), "O1": (*at(94, -46), "O")}
        bonds += [("C5", "O5", 1), ("C1", "O1", 2)]
    c.molecule(atoms, bonds, 19)
    for name, dx, dy in (("1", 88, 8), ("2", 54, 50), ("3", -38, 60), ("4", -88, -4), ("5", -56, -46), ("6", -58, -86)):
        c.text(*at(dx, dy), name, 16, "quiet", True)


@picture(275)
def carbohydrates_ring_closing(c):
    glucose(c, 112, 130, 1.06, False)
    glucose(c, 384, 130, 1.06, True)
    c.curve((141, 88), (152, 104), (165, 114), (180, 124), "accent", dash="5 6")
    c.reversible(228, 272, 130)
    c.text(112, 258, "open chain", bold=True)
    c.text(384, 258, "closed ring", bold=True)


@picture(250)
def carboxylic_acids_two_targets(c):
    c.dot(345, 112, 23, "tint", "accent")
    c.dot(195, 112, 23, "tint", "accent")
    c.molecule({"R": (120, 154, "R"), "C": (195, 112, "C"), "O": (195, 36, "O"), "Oh": (270, 154, "O"), "H": (345, 112, "H")},
               [("R", "C", 1), ("C", "O", 2), ("C", "Oh", 1), ("Oh", "H", 1)], 24)
    c.arrow((385, 62), (362, 90), color="accent", width=3)
    c.text(400, 42, "a base goes here", bold=True)
    c.arrow((195, 205), (195, 141), color="accent", width=3)
    c.text(195, 226, "a nucleophile goes here", bold=True)


@picture(260)
def chemical_equilibrium_two_starts(c):
    for x, letter, fill in ((125, "A", "soft"), (375, "B", "tint")):
        c.add(f"M{x - 47} 130H{x + 47}L{x + 78} 190Q{x + 84} 206 {x + 68} 206H{x - 68}Q{x - 84} 206 {x - 78} 190Z", fill)
        c.line((x - 47, 130), (x + 47, 130), width=2, color="quiet")
        c.add(f"M{x - 20} 24V78L{x - 78} 190Q{x - 84} 206 {x - 68} 206H{x + 68}Q{x + 84} 206 {x + 78} 190L{x + 20} 78V24", None, "ink", 3)
        c.line((x - 27, 24), (x + 27, 24), width=3)
        c.text(x, 169, letter, 38, bold=True)
        c.text(x, 238, f"starts as {letter} only")


@picture(160)
def chemical_equilibrium_two_rates(c):
    c.text(105, 80, "A", 44, bold=True)
    c.text(395, 80, "B", 44, bold=True)
    c.arrow((150, 69), (350, 69), width=3, size=15)
    c.arrow((350, 91), (150, 91), width=3, size=15)
    c.text(250, 42, "k_1", 26)
    c.text(250, 117, "k_2", 26)


@picture(290)
def circulatory_system_gauges(c):
    names = (("large", "arteries"), ("arterioles",), ("capillaries",), ("veins",))
    c.box(40, 105, 420, 66, 4, "soft")
    for i, lines in enumerate(names):
        x = 40 + 105 * i
        if i:
            c.line((x, 105), (x, 171), width=2)
        c.texts(x + 52.5, 138 - 11 * (len(lines) - 1), *lines, gap=22)
    for i in range(5):
        x = 40 + 105 * i
        c.line((x, 105), (x, 78), width=3, color="accent")
        c.dot(x, 62, 17, "tint", "accent", 2.5)
        c.text(x, 62, "P", 17, bold=True)
    c.text(250, 22, "P = pressure gauge", color="accent")
    c.arrow((450, 171), (450, 244), (345, 244), width=3, size=14)
    c.arrow((155, 244), (50, 244), (50, 171), width=3, size=14)
    c.box(160, 219, 180, 50, 25, "paper")
    c.text(250, 244, "heart and lungs")


@picture(345)
def citric_acid_cycle_carbon_count(c):
    x, y, r = 250, 190, 100
    at = lambda degrees, radius=r: (x + radius * math.sin(math.radians(degrees)), y - radius * math.cos(math.radians(degrees)))

    def arc(start, end):
        a, b = at(start), at(end - 5)
        c.add(f"M{number(a[0])} {number(a[1])}A{r} {r} 0 0 1 {number(b[0])} {number(b[1])}", None, "ink", 3)
        tip, back = at(end), at(end - 8)
        c.head(*tip, math.atan2(tip[1] - back[1], tip[0] - back[0]), "ink", 14)
    nodes = ((-50, "4"), (50, "6"), (130, "5"), (230, "4"))
    for (a, _), b in zip(nodes, (50, 130, 230, 310)):
        arc(a + 17, b - 17)
    for degrees, count in nodes:
        px, py = at(degrees)
        c.dot(px, py, 26, "soft", "ink", 2.5)
        c.text(px, py, count, 26, bold=True)
    c.texts(x, y - 11, "number of", "carbons", gap=22, color="quiet")
    c.curve((250, 30), (250, 62), (258, 84), (281, 92), "accent", 3)
    c.text(250, 14, "2 carbons come in", color="accent", bold=True)
    c.curve(at(74), (366, 176), (392, 176), (414, 176), "accent", 3)
    c.text(448, 176, "CO_2", color="accent", bold=True)
    c.curve(at(166), (274, 308), (292, 322), (318, 322), "accent", 3)
    c.text(352, 322, "CO_2", color="accent", bold=True)
    c.text(110, 92, "start", bold=True)


@picture(285)
def dna_as_genetic_material_virus(c):
    c.box(20, 150, 265, 112, 56, "soft", width=3)
    c.text(152, 218, "bacterium")
    for way in (-1, 1):
        c.line((120, 126), (120 + way * 24, 112), (120 + way * 36, 149), width=3)
    c.box(112, 84, 16, 65, 2, "mid", width=2.5)
    c.line((120, 14), (150, 31), (150, 66), (120, 84), (90, 66), (90, 31), fill="mid", close=True, width=4)
    c.add("M103 38C112 28 118 46 126 36S140 40 134 48S112 46 106 56S122 64 132 58", None, "accent", 4)
    c.line((154, 66), (182, 76), width=1.5, color="quiet")
    c.text(187, 78, "protein coat", at="start")
    c.line((140, 44), (182, 34), width=1.5, color="accent")
    c.text(187, 32, "DNA", at="start", color="accent", bold=True)
    c.add("M345 88H401V232A28 28 0 0 1 345 232Z", "soft")
    c.add("M345 40V232A28 28 0 0 0 401 232V40", None, "ink", 3)
    c.line((338, 40), (408, 40), width=3)
    c.line((345, 88), (401, 88), width=2, color="quiet")
    for y, name in ((155, "liquid"), (244, "bottom")):
        c.line((390, y), (416, y), width=1.5, color="quiet")
        c.text(422, y, name, at="start")


def curves(c, x0, x1, y0, y1, most, shown):
    """Axes, then rate = top × s / (Km + s) for each of `shown`, in units of `most` substrate and a top of 1."""
    at = lambda s, v: (x0 + (x1 - x0) * s / most, y0 - (y0 - y1) * v)
    c.arrow((x0, y0), (x0, y1 - 22))
    c.arrow((x0, y0), (x1 + 12, y0))
    for top, km, color, dash in shown:
        points = [at(most * (i / 60) ** 2, top * most * (i / 60) ** 2 / (km + most * (i / 60) ** 2)) for i in range(61)]
        c.line(*points, color=color, width=4, dash=dash)
    return at


@picture(305)
def enzyme_control_competitive(c):
    at = curves(c, 92, 475, 262, 50, 18, ((1, 1, "ink", None), (1, 3, "accent", "9 8")))
    c.line(at(0, 1), at(18, 1), color="quiet", width=2, dash="2 6")
    c.text(84, 50, "V_{max}", at="end")
    c.text(84, 156, "½ V_{max}", at="end")
    c.line(at(0, 0.5), at(3, 0.5), color="quiet", width=2, dash="2 6")
    for km, color in ((1, "ink"), (3, "accent")):
        c.line(at(km, 0.5), at(km, 0), color=color, width=2, dash="2 6")
        c.dot(*at(km, 0.5), 6, color)
    c.text(113, 283, "K_m", at="middle")
    c.text(148, 283, "apparent K_m", at="start", color="accent")
    c.text(232, 29, "no inhibitor", at="start")
    c.line((228, 33), (205, 72), color="quiet", width=1.5)
    c.texts(300, 148, "with the competitive", "inhibitor", at="start", color="accent", size=17)
    c.line((318, 134), (306, 106), color="accent", width=1.5)
    c.text(92, 14, "rate")
    c.text(430, 283, "substrate")


@picture(330)
def enzyme_control_noncompetitive(c):
    at = curves(c, 62, 475, 255, 55, 20, ((1, 2, "ink", None), (0.5, 2, "accent", "9 8")))
    for value, label in ((1, "80"), (0.5, "40"), (0.25, "20")):
        c.text(54, at(0, value)[1], label, at="end")
    c.line(at(0, 1), at(20, 1), color="quiet", width=2, dash="2 6")
    c.line(at(0, 0.5), at(20, 0.5), color="quiet", width=2, dash="2 6")
    c.line(at(0, 0.25), at(2, 0.25), color="accent", width=2, dash="2 6")
    c.line(at(2, 0.5), at(2, 0), color="quiet", width=2, dash="2 6")
    c.dot(*at(2, 0.5), 6, "ink")
    c.dot(*at(2, 0.25), 6, "accent")
    c.text(at(2, 0)[0], 275, "2 mM")
    c.text(20, 14, "rate, in µmol/min", at="start")
    c.text(425, 275, "substrate")
    c.text(330, 110, "no inhibitor")
    c.text(330, 190, "with X", color="accent")
    c.text(268, 312, "Each curve reaches half its top rate at 2 mM.", 17)


@picture(420)
def excretory_system_nephron(c):
    for y, fill in ((125, "soft"), (210, "mid"), (295, "deep")):
        c.add(f"M0 {y}H500V{y + 85}H0Z", fill)

    def tube(d, width=18):
        c.add(d, None, "ink", width)
        c.add(d, None, "paper", width - 5)
    tube("M76 62C100 62 94 90 112 90S124 54 142 56S165 78 165 100V322A32 32 0 0 0 229 322V232")
    tube("M229 232V100C229 72 240 56 256 56S276 92 296 92S318 52 340 52H392", 24)
    c.dot(60, 62, 21, "paper", "ink", 2.5)
    c.dot(60, 62, 11, "tint", "accent", 2)
    c.add("M388 26H412V380H388Z", "paper")
    c.line((388, 42), (388, 26), (412, 26), (412, 380), width=2.5)
    c.line((388, 62), (388, 380), width=2.5)
    for y in (222, 282):
        c.arrow((154, y), (116, y), width=3, size=13)
        c.text(85, y, "water")
    for y in (150, 184):
        c.arrow((243, y), (283, y), color="accent", width=3, size=13)
        c.text(308, y, "salt", color="accent", bold=True)
    for y in (255, 315):
        c.line((412, y - 7), (412, y + 7), color="paper", width=5)
        for end in (y - 10, y + 10):
            c.line((406, end), (418, end), width=3)
        c.arrow((400, y), (444, y), width=3, size=13)
        c.text(472, y, "water", 17)
    c.text(316, 285, "water channels", 17)
    for y, start in ((255, 273), (315, 297)):
        c.line((374, start), (404, y + (8 if y < 285 else -8)), width=1.5)
    c.texts(98, 152, "descending", "limb", size=17, gap=20)
    c.texts(313, 216, "thick ascending", "limb", size=17, gap=20)
    c.text(300, 24, "distal tubule", 17)
    c.texts(418, 80, "collecting", "duct", size=16, gap=20, at="start")
    c.text(250, 402, "The medulla is saltier toward the bottom.")


@picture(325)
def fat_and_protein_metabolism_two_places(c):
    def pair(x, y, color="ink"):
        c.line((x, y), (x + 20, y), width=3)
        for dx in (0, 20):
            c.dot(x + dx, y, 8.5, "deep", "ink")

    def row(x, y, joined):
        if joined:
            c.line((x, y), (x + 170, y), width=3)
        for i in range(4):
            pair(x + 50 * i, y)
    for x, title, fill in ((5, "Mitochondrion", "soft"), (255, "Cytoplasm", "paper")):
        c.box(x, 5, 240, 312, 18, fill)
        c.text(x + 120, 32, title, 21, bold=True)
    row(40, 100, True)
    for x in (75, 125, 175):
        c.line((x, 82), (x, 118), color="accent", width=3, dash="5 6")
    c.text(125, 68, "long chain, cut up", 17)
    row(40, 245, False)
    c.text(125, 278, "acetyl groups", 17)
    row(290, 100, False)
    c.text(375, 68, "two-carbon pieces", 17)
    row(290, 245, True)
    c.text(375, 278, "long chain, built", 17)
    for x in (40, 290):
        c.arrow((x, 128), (x, 222), width=3, size=14)
    c.arrow((46, 172), (90, 172), color="accent", width=3)
    c.texts(97, 160, "electrons to", "NAD^+ and FAD", at="start", size=19, gap=25, color="accent")
    c.arrow((340, 172), (296, 172), color="accent", width=3)
    c.texts(347, 160, "electrons", "from NADPH", at="start", size=19, gap=25, color="accent")


@picture(270)
def fluids_narrowing_pipe(c):
    """Widths 90 and 60, so the round pipe's area falls to 4/9 and the speed arrows grow from 40 to 90."""
    for x, level in ((118, 62), (398, 122)):
        c.add(f"M{x - 13} {level}H{x + 13}V190H{x - 13}Z", "mid")
    c.add("M15 145H215C245 145 255 160 285 160H485V220H285C255 220 245 235 215 235H15Z", "mid")
    for x, level in ((118, 62), (398, 122)):
        c.line((x - 13, level), (x + 13, level), color="accent", width=4)
    c.add("M15 145H105V22M131 22V145H215C245 145 255 160 285 160H385V22M411 22V160H485M15 235H215C245 235 255 220 285 220H485", None, "ink", 3)
    for y in (170, 190, 210):
        c.arrow((98, y), (138, y), width=3)
    for y in (178, 202):
        c.arrow((353, y), (443, y), width=3)
    c.text(258, 62, "height of the liquid", 17, "accent")
    c.line((178, 62), (138, 62), color="accent", width=1.5)
    c.line((338, 72), (378, 116), color="accent", width=1.5)
    c.text(250, 254, "arrows: speed of the liquid", 17)


@picture(300)
def immune_system_display(c):
    c.box(12, 40, 288, 225, 70, "soft", width=3)
    c.text(110, 20, "infected cell", bold=True)
    c.add("M58 100C74 78 92 120 106 98S140 88 132 108S96 128 74 120S62 110 58 100", None, "accent", 6)
    c.text(108, 148, "viral protein", 17)
    c.arrow((146, 112), (184, 130), width=3)
    c.text(186, 98, "cut", 17)
    pieces = ((202, 140, 20), (196, 168, -15), (224, 166, 40))
    for x, y, turn in pieces:
        t = math.radians(turn)
        c.line((x - 9 * math.cos(t), y - 9 * math.sin(t)), (x + 9 * math.cos(t), y + 9 * math.sin(t)), color="accent", width=7)
    c.text(195, 196, "pieces", 17)
    c.curve((240, 152), (258, 146), (268, 146), (284, 148), dash="5 6")
    c.line((300, 148), (318, 148), width=5)
    c.line((338, 130), (322, 130), (322, 166), (338, 166), width=5)
    c.line((334, 139), (334, 157), color="accent", width=7)
    c.texts(340, 205, "MHC", "class I", size=17, gap=20)
    c.dot(440, 148, 52, "paper", "ink", 3)
    c.text(446, 148, "T cell", bold=True)
    c.line((388, 148), (370, 148), width=5)
    c.line((352, 134), (370, 134), (370, 162), (352, 162), width=5)
    c.text(385, 84, "receptor", 17)
    c.line((378, 96), (371, 126), color="quiet", width=1.5)


@picture(300)
def light_path_difference(c):
    spot, near, far = (405, 55), (115, 118), (115, 222)
    short, long = math.dist(near, spot), math.dist(far, spot)
    part = (long - short) / long
    end = (far[0] + (spot[0] - far[0]) * part, far[1] + (spot[1] - far[1]) * part)
    for a, b in ((20, 110), (126, 214), (230, 285)):
        c.line((115, a), (115, b), width=7)
    c.line((405, 20), (405, 285), width=5)
    c.line(near, spot, color="quiet", width=3)
    c.line(end, spot, color="quiet", width=3)
    c.line(far, end, color="accent", width=7)
    c.add(f"M{near[0]} {near[1]}A{number(short)} {number(short)} 0 0 0 {number(end[0])} {number(end[1])}", None, "quiet", 2, "2 6")
    c.dot(*spot, 8, "paper", "ink", 3)
    c.text(95, 118, "slit 1", at="end")
    c.text(95, 222, "slit 2", at="end")
    c.text(418, 55, "one spot", at="start", size=17)
    c.text(418, 250, "screen", at="start")
    c.text(178, 250, "path difference", at="start", color="accent", bold=True)
    c.line((174, 246), (140, 218), color="accent", width=1.5)


@picture(260)
def lipids_phospholipid_blocks(c):
    c.box(15, 45, 105, 190, 12, "soft", width=2.5)
    c.text(67, 140, "glycerol")
    for y in (75, 135):
        c.line((120, y), (134, y), width=3)
        c.text(146, y, "O")
        c.line((158, y), (190, y), width=3)
        c.box(190, y - 20, 62, 40, 8, "mid", width=2)
        c.text(221, y, "C=O")
        c.line((252, y), *((252 + 16 * i, y + (10 if i % 2 else -10)) for i in range(1, 14)), (476, y), width=3)
        c.line((174, y - 26), (174, y + 26), color="accent", width=3.5, dash="6 7")
    c.text(174, 26, "base cuts here", color="accent", bold=True)
    c.text(368, 105, "two long tails", 17)
    c.line((120, 205), (165, 205), width=3)
    c.box(165, 181, 125, 48, 10, "soft", width=2.5)
    c.text(227, 205, "phosphate")
    c.line((290, 205), (335, 205), width=3)
    c.box(335, 181, 110, 48, 10, "soft", width=2.5)
    c.text(390, 205, "choline")


def chromatid(c, d, second):
    c.add(d, None, "ink", 24)
    c.add(d, None, "tint" if second else "deep", 19)
    if second:
        c.add(d, None, "accent", 4, "1 9")


@picture(310)
def meiosis_and_variation_sisters(c):
    for x, second in ((130, False), (370, True)):
        for way in (-1, 1):
            chromatid(c, f"M{x + way * 38} 75C{x + way * 30} 120 {x + way * 11} 130 {x + way * 11} 155S{x + way * 30} 195 {x + way * 38} 240", second)
        for way in (-1, 1):
            c.dot(x + way * 33, 100, 7.5, "paper", "ink", 2.5)
    c.text(130, 278, "from one parent")
    c.text(370, 278, "from the other parent")
    for x in (130, 370):
        c.line((x - 38, 50), (x - 38, 42), (x + 38, 42), (x + 38, 50), color="quiet", width=2)
        c.text(x, 22, "sister chromatids", 17)
    c.text(250, 100, "same gene", 17)
    c.line((200, 100), (176, 100), color="quiet", width=1.5)
    c.line((300, 100), (324, 100), color="quiet", width=1.5)


@picture(310)
def meiosis_and_variation_crossover(c):
    c.text(150, 20, "one homolog")
    c.text(350, 20, "its partner")
    chromatid(c, "M150 52V285", False)
    chromatid(c, "M350 52V285", True)
    chromatid(c, "M320 52C320 92 325 97 325 114C325 172 180 207 180 285", True)
    chromatid(c, "M180 52C180 92 175 97 175 114C175 172 320 207 320 285", False)
    for x in (162, 338):
        c.dot(x, 114, 10, "ink")
    c.texts(250, 100, "they", "cross", size=17, gap=20)
    c.arrow((250, 136), (250, 166), color="quiet", width=2)


@picture(330)
def metabolic_regulation_two_sites(c):
    c.add("M130 95H170C178 95 178 100 178 108V132Q178 146 192 146H308Q322 146 322 132V108C322 100 322 95 330 95H370Q405 95 405 130V215"
          "Q405 250 370 250H302C294 250 294 245 294 238V222Q294 206 278 206H222Q206 206 206 222V238C206 245 206 250 198 250H130Q95 250 95 215V130"
          "Q95 95 130 95Z", "soft", "ink", 3)
    c.line(*((213 + 23 * math.cos(math.radians(60 * k)), 120 + 23 * math.sin(math.radians(60 * k))) for k in range(6)), fill="mid", close=True)
    c.box(246, 102, 66, 36, 18, "tint", "accent", 2.5)
    c.text(279, 120, "ATP", bold=True)
    c.text(200, 78, "sugar", 17)
    c.text(250, 30, "active site", 21, bold=True)
    c.line((266, 46), (241, 98), color="quiet", width=1.5)
    c.text(250, 178, "enzyme")
    c.text(250, 300, "allosteric site (empty)", 21, bold=True)
    c.line((250, 284), (250, 236), color="quiet", width=1.5)


@picture(380)
def muscle_system_cover(c):
    def filament(y, open_sites):
        for i in range(10):
            x = 47 + 45 * i
            c.dot(x, y, 24, "soft", "ink", 2.5)
            c.dot(x, y - 8, 8, "accent")
        shift = 10 if open_sites else -8
        c.line((20, y + shift), (480, y + shift), color="ink", width=18)
        c.line((20, y + shift), (480, y + shift), color="deep", width=13)
        for x in (160, 385):
            c.dot(x, y + shift, 20, "mid", "ink", 2.5, ry=14)
            if open_sites:
                c.dot(x, y + shift + 27, 15, "tint", "accent", 2.5)
                c.text(x + 22, y + shift + 32, "Ca^{2+}", at="start", color="accent", bold=True)
    c.text(10, 20, "At rest", bold=True, at="start")
    filament(85, False)
    c.text(67, 133, "actin", 17)
    c.text(185, 133, "troponin", 17)
    c.line((170, 122), (163, 92), color="quiet", width=1.5)
    c.text(330, 133, "tropomyosin", 17)
    c.line((300, 122), (285, 86), color="quiet", width=1.5)
    c.text(10, 200, "With calcium", bold=True, at="start")
    filament(262, True)
    c.text(290, 205, "binding sites", 17, "accent")
    c.line((286, 217), (274, 246), color="accent", width=1.5)
    c.text(250, 358, "The cover has shifted, and the sites show.")


@picture(330)
def nucleotide_roles_shared_phosphate(c):
    x = 250
    c.text(x, 30, "R–CO–O^-", 23)
    c.box(x - 115, 133, 230, 56, 28, "tint", "accent", 3)
    c.text(x, 161, "R–CO–O–PO_3^{2−}", 23)
    c.text(x, 296, "R–CO–NH–R′", 23)
    for y0, y1, step, into, out in ((52, 126, "step 1", "ATP", "ADP"), (196, 272, "step 2", "amine", "phosphate")):
        c.arrow((x, y0), (x, y1), width=3, size=15)
        y = (y0 + y1) / 2 - 3
        c.curve((x - 75, y - 14), (x - 20, y - 14), (x - 4, y - 8), (x - 4, y), head=False)
        c.curve((x + 4, y), (x + 4, y + 12), (x + 20, y + 14), (x + 75, y + 14))
        c.text(x - 84, y - 14, into, at="end", bold=True)
        c.text(x + 84, y + 14, out, at="start", bold=True)
        c.text(40, y + 3, step, color="quiet")


@picture(310)
def oxidative_phosphorylation_two_machines(c):
    c.add("M0 105H500V175H0Z", "soft")
    for x in range(12, 500, 17):
        for y in (105, 175):
            c.dot(x, y, 7, "mid", "quiet", 1.5)
    c.text(250, 20, "intermembrane space", color="quiet")
    c.text(190, 285, "matrix", color="quiet")
    c.box(35, 84, 205, 112, 34, "mid", width=3)
    c.texts(137, 129, "electron", "transport chain", gap=23, bold=True)
    c.box(345, 90, 70, 98, 14, "tint", "accent", 3)
    c.box(371, 186, 18, 34, 3, "tint", "accent", 3)
    c.dot(380, 242, 46, "tint", "accent", 3, ry=30)
    c.text(380, 62, "ATP synthase", bold=True)
    c.texts(292, 129, "inner", "membrane", size=17, gap=21)


@picture(290)
def phenols_and_quinones_oxidation(c):
    def ring(x, top, doubles, outside):
        spots = [(x + 50 * math.sin(math.radians(60 * k)), 135 - 50 * math.cos(math.radians(60 * k))) for k in range(6)]
        atoms = {str(k): p for k, p in enumerate(spots)} | {"T": (x, 35, top), "B": (x, 235, top)}
        c.molecule(atoms, [(str(k), str((k + 1) % 6), 2 if k in doubles else 1, {"inner": 1} if k in doubles else {}) for k in range(6)]
                   + [("0", "T", outside), ("3", "B", outside)], 23)
    ring(115, "OH", (0, 2, 4), 1)
    ring(385, "O", (1, 4), 2)
    c.arrow((200, 135), (300, 135), color="accent", width=3, size=15)
    c.text(250, 112, "oxidation", color="accent", bold=True)
    c.text(115, 273, "hydroquinone")
    c.text(385, 273, "quinone")


@picture(160)
def reaction_kinetics_rate_law(c):
    for x, part, meaning, color in ((95, "rate", "how fast", "ink"), (265, "k", "how readily", "accent"), (415, "[A]", "how much", "ink")):
        c.text(x, 50, part, 42, color, True)
        c.line((x, 82), (x, 108), color="quiet", width=2)
        c.text(x, 130, meaning)
    c.text(182, 50, "=", 38)
    c.text(335, 50, "×", 38)


@picture(170)
def reaction_kinetics_arrhenius(c):
    c.text(75, 130, "k = A × e", 46, bold=True, at="start")
    x = 75 + layout("k = A × e", 46, True)[1] + 4
    for part, size, dy, color in (("−", 32, 0, "ink"), ("E", 32, 0, "accent"), ("a", 24, 9, "accent"), ("/", 32, 0, "ink"), ("R", 32, 0, "ink"), ("T", 32, 0, "accent")):
        wide = layout(part, size, True)[1]
        c.text(x, 102 + dy, part, size, color, True, at="start")
        if part in "ET":
            middle, way = x + wide / 2, -1 if part == "E" else 1
            c.arrow((middle + way * 14, 48), (middle, 82), color="accent", width=3)
            c.text(middle + way * 30, 28, "catalyst" if part == "E" else "warming")
        x += wide + 1


@picture(330)
def skeletal_system_growth_plate(c):
    c.add("M60 118C48 78 62 40 105 34C132 30 142 46 165 46S200 28 228 34C268 42 280 80 268 118Z", "soft", "ink", 3)
    c.add("M60 118H268C268 134 264 142 258 150H70C64 142 60 134 60 118Z", "tint", "accent", 3)
    for i in range(12):
        for y in (127, 140):
            c.dot(80 + 15.5 * i, y, 3, "accent")
    c.add("M70 150H258C240 190 222 200 220 245V312H108V245C106 200 88 190 70 150Z", "soft")
    c.add("M108 312V245C106 200 88 190 70 150H258C240 190 222 200 220 245V312", None, "ink", 3)
    for y, x, lines in ((78, 270, ("end of the bone",)), (134, 266, ("growth plate", "(cartilage)")), (250, 222, ("shaft (bone)",))):
        c.line((x, y), (308, y), color="quiet", width=1.5)
        c.texts(315, y, *lines, at="start", gap=23)


@picture(300)
def stress_cortisol_brake(c):
    for y, name in ((40, "hypothalamus"), (145, "pituitary"), (250, "adrenal cortex")):
        c.box(55, y - 25, 165, 50, fill="soft", width=2.5)
        c.text(137, y, name)
    for y, name in ((65, "CRH"), (170, "ACTH")):
        c.arrow((137, y + 3), (137, y + 52), width=3, size=14)
        c.text(122, y + 26, name, at="end", bold=True)
    c.arrow((223, 250), (345, 250), width=3, size=14)
    c.text(395, 250, "cortisol", bold=True, color="accent")
    for x, y in ((380, 145), (425, 40)):
        c.line((x, 234), (x, y), (232, y), color="accent", width=3, dash="7 8")
        c.line((228, y - 13), (228, y + 13), color="accent", width=4)
        c.dot(290, y, 14, "paper", "accent", 2.5)
        c.line((283, y), (297, y), color="accent", width=3)


@picture(320)
def sugar_tautomerism_open_chain(c):
    glucose(c, 240, 165, 1.55, False)


@picture(265)
def sugar_tautomerism_enediol(c):
    def chain(x, first, atoms, bonds):
        c.molecule({"1": (x, 82, "C"), "2": (x, 142, "C"), "R": (x, 200, "R")} | {k: v for k, v in atoms.items()}, [("2", "R", 1), ("1", "2", first)] + bonds)
        c.text(x - 22, 88, "1", 16, "quiet", True)
        c.text(x - 16, 160, "2", 16, "quiet", True)
    chain(82, 1, {"O": (128, 46, "O"), "H": (36, 46, "H"), "h": (30, 142, "H"), "o": (134, 142, "OH")},
          [("1", "O", 2), ("1", "H", 1), ("2", "h", 1), ("2", "o", 1)])
    chain(262, 2, {"O": (308, 46, "OH"), "H": (216, 46, "H"), "o": (314, 142, "OH")}, [("1", "O", 1), ("1", "H", 1), ("2", "o", 1)])
    c.reversible(160, 206, 112)
    c.reversible(345, 385, 112)
    c.box(398, 32, 92, 180, 12, None, "accent", 2.5, "7 8")
    c.text(444, 122, "?", 42, "accent", True)
    c.text(200, 245, "R = carbons 3 to 6")


@picture(235)
def thermodynamics_heat_and_work(c):
    c.add("M130 55H320V170H130Z", "soft")
    c.line((365, 55), (130, 55), (130, 170), (365, 170), width=4)
    for x, y in ((155, 80), (190, 110), (160, 145), (225, 75), (245, 130), (210, 152), (280, 95), (292, 148), (255, 102)):
        c.dot(x, y, 5, "quiet")
    c.box(312, 57, 16, 111, 2, "deep", width=2.5)
    c.box(328, 106, 62, 12, 3, "deep", width=2.5)
    c.arrow((30, 112), (122, 112), color="accent", width=5, size=18)
    c.texts(65, 62, "heat in", "Q", gap=24, bold=True, color="accent")
    c.arrow((400, 112), (485, 112), width=5, size=18)
    c.texts(435, 62, "work out", "W", gap=24, bold=True)
    c.text(225, 200, "gas")
    c.text(345, 200, "piston")
    c.line((340, 189), (323, 173), color="quiet", width=1.5)


LOOSE = ((377, 143), (467, 106), (417, 124), (358, 163), (411, 176), (333, 117), (333, 176), (430, 99), (439, 176), (445, 124), (350, 94), (403, 93), (361, 120), (337, 144), (383, 176), (432, 149), (404, 149), (390, 118), (467, 176), (460, 149))


@picture(240)
def thermodynamics_melting(c):
    for x, name in ((15, "solid"), (315, "liquid")):
        c.box(x, 15, 170, 180, 10, "paper", width=3)
        c.text(x + 85, 219, name, bold=True)
    for row in range(4):
        for column in range(5):
            c.dot(40 + 30 * column, 179 - 30 * row, 13, "deep", "ink")
    for x, y in LOOSE:
        c.dot(x, y, 13, "deep", "ink")
    c.arrow((200, 105), (300, 105), color="accent", width=5, size=18)
    c.text(250, 78, "heat in", bold=True, color="accent")


# Files

def made():
    """Every file of the catalog folder, by its path inside it."""
    info = {"author": "xcode", "version": 1}
    out = {"Contents.json": json.dumps({"info": info}, separators=(",", ":")) + "\n"}
    wrong = []
    for name, (height, draw) in PICTURES.items():
        canvas = Canvas(height)
        draw(canvas)
        for i, (x0, y0, x1, y1, text) in enumerate(canvas.boxes):
            if x0 < 2 or y0 < 2 or x1 > WIDTH - 2 or y1 > height - 2:
                wrong.append(f"{name}: “{text}” runs off the picture")
            wrong += [f"{name}: “{text}” touches “{other}”" for a0, b0, a1, b1, other in canvas.boxes[:i]
                      if min(x1, a1) - max(x0, a0) > 1 and min(y1, b1) - max(y0, b0) > 1]
        folder = f"{name}.imageset"
        out[f"{folder}/{name}.svg"], out[f"{folder}/{name}_dark.svg"] = canvas.svg(False), canvas.svg(True)
        out[f"{folder}/Contents.json"] = json.dumps({
            "images": [{"filename": f"{name}.svg", "idiom": "universal"},
                       {"appearances": [{"appearance": "luminosity", "value": "dark"}], "filename": f"{name}_dark.svg", "idiom": "universal"}],
            "info": info, "properties": {"preserves-vector-representation": True}}, separators=(",", ":")) + "\n"
    if wrong:
        raise SystemExit("\n".join(wrong))
    return out


def differences(catalog=CATALOG):
    """The files that don't match this script, whether changed, missing or left over."""
    want = made()
    have = {str(p.relative_to(catalog)): p.read_text(encoding="utf-8") for p in catalog.rglob("*") if p.is_file() and p.name != ".DS_Store"}
    return sorted(path for path in want.keys() | have.keys() if want.get(path) != have.get(path))


if __name__ == "__main__":
    if sys.argv[1:2] == ["--glyphs"]:
        medium, bold = map(font_outlines, sys.argv[2:4])
        GLYPHS.write_text(json.dumps({
            "license": "Outlines from Inter, Copyright (c) 2016 The Inter Project Authors (https://github.com/rsms/inter), under the SIL Open Font License 1.1, "
                       "https://openfontlicense.org",
            "medium": medium, "bold": bold}, ensure_ascii=False, separators=(",", ":")).replace('],"', '],\n"') + "\n", encoding="utf-8")
    elif "--check" in sys.argv[1:]:
        if changed := differences():
            sys.exit("\n".join(["These files don't match make_pictures.py:"] + changed))
        print(f"{len(PICTURES)} pictures match")
    else:
        files = made()
        for path in differences():
            target = CATALOG / path
            if path in files:
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(files[path], encoding="utf-8")
            else:
                target.unlink()
                if not any(target.parent.iterdir()):
                    target.parent.rmdir()
        print(f"Wrote {len(PICTURES)} pictures")
