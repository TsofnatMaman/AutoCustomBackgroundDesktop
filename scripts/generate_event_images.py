"""Draws the sample pictures of the event folders in backgrounds/ (see "schedule" in Src/config.json).

Flat illustrations with a Hebrew caption, 1920x1080, with no people in them. They give the
schedule real folders to choose from: several pictures, one, none (aseret-yemei-teshuva
holds only a README) or no folder at all (the other rules).

    python3 scripts/generate_event_images.py [folder]   # needs Pillow (with raqm) and numpy

The drawing is done at twice the size and reduced, so the edges are smooth.
"""

import math
import random
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFont

W, H, SS = 1920, 1080, 2
FONT_BOLD = "/usr/share/fonts/truetype/freefont/FreeSerifBold.ttf"
FONT_PLAIN = "/usr/share/fonts/truetype/freefont/FreeSerif.ttf"
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "backgrounds"


def rgb(value):
    value = value.lstrip("#")
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


class Canvas:
    """Draws in the coordinates of a 1920x1080 picture on a bigger image."""

    def __init__(self, top, bottom, mid=None):
        t, b = np.array(rgb(top), float), np.array(rgb(bottom), float)
        ramp = np.linspace(0, 1, H * SS)[:, None]
        if mid:
            m = np.array(rgb(mid), float)
            colors = np.where(ramp < 0.55, t + (m - t) * (ramp / 0.55), m + (b - m) * ((ramp - 0.55) / 0.45))
        else:
            colors = t + (b - t) * ramp
        pixels = np.repeat(colors[:, None, :], W * SS, axis=1).astype(np.uint8)
        self.image = Image.fromarray(pixels, "RGB")
        self.draw = ImageDraw.Draw(self.image, "RGBA")

    def p(self, points):
        return [(x * SS, y * SS) for x, y in points]

    def poly(self, points, fill):
        self.draw.polygon(self.p(points), fill=fill if isinstance(fill, tuple) else rgb(fill))

    def ellipse(self, cx, cy, rx, ry, fill, outline=None, width=0):
        box = [(cx - rx) * SS, (cy - ry) * SS, (cx + rx) * SS, (cy + ry) * SS]
        self.draw.ellipse(box, fill=fill if isinstance(fill, tuple) or fill is None else rgb(fill),
                          outline=outline if outline is None or isinstance(outline, tuple) else rgb(outline), width=width * SS)

    def rect(self, x0, y0, x1, y1, fill, radius=0):
        box = [x0 * SS, y0 * SS, x1 * SS, y1 * SS]
        fill = fill if isinstance(fill, tuple) else rgb(fill)
        if radius:
            self.draw.rounded_rectangle(box, radius * SS, fill=fill)
        else:
            self.draw.rectangle(box, fill=fill)

    def line(self, points, fill, width):
        self.draw.line(self.p(points), fill=fill if isinstance(fill, tuple) else rgb(fill), width=int(width * SS), joint="curve")

    def glow(self, cx, cy, radius, color, strength=0.55):
        """A soft round light."""
        layer = Image.new("RGBA", self.image.size, (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        steps = 40
        for i in range(steps):
            r = radius * (1 - i / steps)
            a = int(255 * strength * (i / steps) ** 2 / 4)
            d.ellipse([(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS], fill=rgb(color) + (a,))
        self.image = Image.alpha_composite(self.image.convert("RGBA"), layer).convert("RGB")
        self.draw = ImageDraw.Draw(self.image, "RGBA")

    def masked(self, color, shape):
        """Fills what `shape(draw)` draws in white on a mask."""
        mask = Image.new("L", self.image.size, 0)
        shape(ImageDraw.Draw(mask), lambda pts: [(x * SS, y * SS) for x, y in pts])
        self.image.paste(Image.new("RGB", self.image.size, rgb(color)), (0, 0), mask)
        self.draw = ImageDraw.Draw(self.image, "RGBA")

    def text(self, x, y, text, size, fill="#ffffff", bold=True, anchor="ms"):
        font = ImageFont.truetype(FONT_BOLD if bold else FONT_PLAIN, size * SS)
        kwargs = dict(font=font, anchor=anchor, direction="rtl", language="he")
        self.draw.text((x * SS + 3 * SS, y * SS + 3 * SS), text, fill=(0, 0, 0, 110), **kwargs)
        self.draw.text((x * SS, y * SS), text, fill=rgb(fill), **kwargs)

    def stars(self, count, seed, area=(0, 0, W, H * 0.6)):
        rnd = random.Random(seed)
        for _ in range(count):
            x, y = rnd.uniform(area[0], area[2]), rnd.uniform(area[1], area[3])
            r = rnd.choice([1.2, 1.5, 2, 2.6, 3.4])
            self.ellipse(x, y, r, r, (255, 255, 235, rnd.randint(150, 255)))

    def hills(self, base, amplitude, color, phase, wavelength=700):
        pts = [(x, base + amplitude * math.sin((x + phase) / wavelength * 2 * math.pi) + amplitude * 0.4 * math.sin((x + phase) / (wavelength * 0.43))) for x in range(-20, W + 40, 20)]
        self.poly(pts + [(W + 40, H + 20), (-20, H + 20)], color)

    def save(self, path):
        small = self.image.resize((W, H), Image.LANCZOS)
        path.parent.mkdir(parents=True, exist_ok=True)
        small.save(path, optimize=True)
        print(f"{path.relative_to(OUT.parent)}  {path.stat().st_size // 1024} KB")


def bezier(p0, p1, p2, p3, n=60):
    out = []
    for i in range(n + 1):
        t = i / n
        a, b, c, d = (1 - t) ** 3, 3 * (1 - t) ** 2 * t, 3 * (1 - t) * t ** 2, t ** 3
        out.append((a * p0[0] + b * p1[0] + c * p2[0] + d * p3[0], a * p0[1] + b * p1[1] + c * p2[1] + d * p3[1]))
    return out


def tube(center, w0, w1):
    """A polygon around a curve that gets wider from w0 to w1."""
    left, right = [], []
    n = len(center)
    for i, (x, y) in enumerate(center):
        ax, ay = center[min(i + 1, n - 1)]
        bx, by = center[max(i - 1, 0)]
        dx, dy = ax - bx, ay - by
        length = math.hypot(dx, dy) or 1
        nx, ny = -dy / length, dx / length
        w = (w0 + (w1 - w0) * i / (n - 1)) / 2
        left.append((x + nx * w, y + ny * w))
        right.append((x - nx * w, y - ny * w))
    return left + right[::-1]


def shofar(c, ox, oy, scale, color="#c98a2b", shade="#8a5a14"):
    path = [(ox + x * scale, oy + y * scale) for x, y in bezier((0, 0), (260, -230), (620, -210), (760, 90))]
    body = tube(path, 34 * scale, 170 * scale)
    c.poly(body, shade)
    inner = [(ox + x * scale, oy + (y - 6) * scale) for x, y in bezier((0, 0), (260, -230), (620, -210), (760, 90))]
    c.poly(tube(inner, 26 * scale, 140 * scale), color)
    c.ellipse(path[-1][0], path[-1][1], 52 * scale, 88 * scale, "#4b2e0a")
    c.ellipse(path[0][0], path[0][1], 14 * scale, 14 * scale, "#4b2e0a")


def crescent(c, cx, cy, r, color):
    def shape(d, s):
        d.ellipse([(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS], fill=255)
        d.ellipse([(cx - r + r * 0.55) * SS, (cy - r - r * 0.12) * SS, (cx + r + r * 0.55) * SS, (cy + r - r * 0.12) * SS], fill=0)
    c.masked(color, shape)


def flame(c, x, y, h, color="#ffb02e", core="#fff2a8"):
    pts = [(x, y - h)] + [(x + math.sin(a) * h * 0.28, y - h * 0.45 + math.cos(a) * h * 0.45) for a in [i * math.pi / 8 for i in range(-4, 5)]]
    c.glow(x, y - h * 0.5, h * 2.4, "#ffb02e", 0.8)
    c.poly([(x, y - h), (x + h * 0.32, y - h * 0.35), (x + h * 0.2, y), (x - h * 0.2, y), (x - h * 0.32, y - h * 0.35)], color)
    c.poly([(x, y - h * 0.62), (x + h * 0.14, y - h * 0.25), (x + h * 0.08, y), (x - h * 0.08, y), (x - h * 0.14, y - h * 0.25)], core)


def candle(c, x, base, h, w, body="#f1ead8", lit=True):
    c.rect(x - w / 2, base - h, x + w / 2, base, body, radius=6)
    c.rect(x - w / 2, base - h, x - w / 6, base, "#ffffff80")
    c.line([(x, base - h), (x, base - h - 14)], "#2a2118", 4)
    if lit:
        flame(c, x, base - h - 12, 58)


def title(c, main, sub=None, color="#ffffff", y=930, sub_color=None):
    # a soft band, so the words can be read over any picture
    dark = sum(rgb(color)) > 380
    c.rect(0, y - 135, W, H, (0, 0, 0, 70) if dark else (255, 255, 255, 110))
    c.text(W / 2, y, main, 118, color)
    if sub:
        c.text(W / 2, y + 70, sub, 54, sub_color or color, bold=False)


# ---- the pictures ------------------------------------------------------------------

def elul_1():  # a shofar at dawn
    c = Canvas("#1d2a5c", "#f2a65a", "#8a5f9e")
    c.stars(120, 11, (0, 0, W, 420))
    c.glow(1450, 640, 560, "#ffd27a", 0.9)
    c.ellipse(1450, 690, 130, 130, "#ffd27a")
    c.hills(760, 40, "#3a3466", 0)
    c.hills(850, 36, "#2a2550", 300)
    c.hills(950, 30, "#1b1a3d", 650)
    shofar(c, 280, 700, 1.05)
    title(c, "אני לדודי ודודי לי", "אלול")
    return c


def elul_2():  # the moon of Elul over the night
    c = Canvas("#0b1330", "#243a73")
    c.stars(260, 5)
    c.glow(1350, 330, 520, "#cfe3ff", 0.7)
    crescent(c, 1350, 330, 150, "#f4f1de")
    c.hills(830, 30, "#16223f", 100)
    c.hills(930, 26, "#0d1630", 500)
    title(c, "דרשו ה׳ בהימצאו", "אלול")
    return c


def elul_3():  # the sun over a road
    c = Canvas("#2b3f7a", "#ffcf7a", "#ee9d6c")
    c.glow(960, 640, 700, "#fff0b0", 0.9)
    c.ellipse(960, 650, 150, 150, "#fff3c4")
    c.hills(720, 22, "#7a6a8e", 100, 900)
    c.hills(790, 30, "#4d4a78", 400, 800)
    c.poly([(930, 700), (990, 700), (1500, H), (420, H)], "#d9b27c")
    c.poly([(950, 700), (970, 700), (1010, H), (910, H)], "#f1d9a8")
    title(c, "ימי רחמים ורצון", "אלול", y=925)
    return c


def rosh_hashana_1():  # an apple and honey
    c = Canvas("#fbe4b8", "#e9b872", "#f3cc8a")
    c.glow(960, 500, 650, "#fff4d4", 0.9)
    c.ellipse(960, 860, 520, 80, (90, 55, 20, 70))
    # honey jar
    c.rect(1080, 480, 1480, 860, "#e3a21a", radius=60)
    c.rect(1100, 500, 1170, 840, "#ffd96a", radius=30)
    c.rect(1060, 440, 1500, 520, "#7a4a12", radius=26)
    c.rect(1100, 400, 1460, 450, "#a8671b", radius=22)
    c.poly([(1180, 560), (1380, 560), (1380, 600), (1330, 640), (1330, 700), (1300, 700), (1300, 620), (1180, 600)], "#fff1b0")
    # apple
    c.ellipse(700, 620, 250, 235, "#c4161c")
    c.ellipse(610, 560, 60, 90, "#e84a4d")
    c.poly([(700, 410), (720, 380), (740, 410), (730, 470), (700, 470)], "#6b3b12")
    c.poly([(740, 410), (860, 350), (900, 420), (790, 450)], "#3e8a3a")
    title(c, "שנה טובה ומתוקה", "ראש השנה", "#5a2e0a", y=930)
    return c


def rosh_hashana_2():  # a pomegranate
    c = Canvas("#2c1a33", "#7a2a3d", "#4d2040")
    c.glow(960, 470, 620, "#ff8da1", 0.6)
    c.ellipse(960, 560, 300, 285, "#b3122f")
    c.ellipse(860, 470, 80, 120, "#d6384f")
    c.poly([(850, 300), (900, 340), (960, 270), (1020, 340), (1070, 300), (1060, 395), (860, 395)], "#8c0f26")
    rnd = random.Random(3)
    for _ in range(46):
        a, r = rnd.uniform(0, 2 * math.pi), rnd.uniform(0, 200)
        c.ellipse(960 + r * math.cos(a) * 1.2, 570 + r * math.sin(a), 11, 11, (255, 200, 205, 190))
    c.ellipse(1500, 640, 120, 110, "#b3122f")
    c.ellipse(1500, 640, 90, 80, "#e24a62")
    c.poly([(1460, 545), (1500, 570), (1540, 545), (1530, 585), (1470, 585)], "#8c0f26")
    title(c, "לשנה טובה תיכתבו ותיחתמו", "ראש השנה")
    return c


def zom_gedalia_1():  # one candle
    c = Canvas("#10151f", "#33415c", "#1d2638")
    c.glow(960, 520, 520, "#ffb870", 0.7)
    candle(c, 960, 800, 300, 78)
    c.ellipse(960, 810, 200, 34, (0, 0, 0, 110))
    c.rect(780, 800, 1140, 840, "#6b5b43", radius=18)
    title(c, "שובה ישראל עד ה׳ אלוקיך", "צום גדליה", "#e5e9f2")
    return c


def yom_kipur_1():  # open gates of light
    c = Canvas("#dfe9f5", "#ffffff", "#f7f1dc")
    c.glow(960, 470, 760, "#fff2b0", 1.0)
    for sign in (-1, 1):
        x = 960 + sign * 300
        c.poly([(960 + sign * 120, 150), (960 + sign * 120, 800), (x + sign * 220, 880), (x + sign * 220, 70)], "#c9d4e4")
        c.poly([(960 + sign * 120, 150), (960 + sign * 120, 800), (960 + sign * 150, 790), (960 + sign * 150, 170)], "#aebbd0")
    c.poly([(840, 150), (1080, 150), (1280, 800), (640, 800)], (255, 244, 190, 150))
    c.rect(380, 800, 1540, 836, "#d4af37", radius=14)
    c.rect(300, 836, 1620, 870, "#b8962e", radius=12)
    title(c, "גמר חתימה טובה", "יום כיפור", "#2d3a55")
    return c


def chanukah(n):  # a hanukkiah with n lights and the shamash
    names = ["ראשון", "שני", "שלישי", "רביעי", "חמישי", "שישי", "שביעי", "שמיני"]
    c = Canvas("#0a1230", "#1f3b7a", "#142457")
    c.stars(180, 20 + n, (0, 0, W, 640))
    c.ellipse(960, 800, 640, 38, (0, 0, 0, 120))
    c.rect(780, 790, 1140, 830, "#b88a2a", radius=16)
    c.rect(930, 560, 990, 800, "#d4a437", radius=14)
    c.poly(bezier((330, 640), (330, 800), (700, 800), (960, 690))
           and tube(bezier((330, 640), (340, 790), (700, 800), (960, 700)), 20, 36), "#d4a437")
    c.poly(tube(bezier((1590, 640), (1580, 790), (1220, 800), (960, 700)), 20, 36), "#d4a437")
    xs = [330 + i * 180 for i in range(4)] + [1050 + i * 180 for i in range(4)]
    xs = [330, 510, 690, 870, 1050, 1230, 1410, 1590]
    xs = [x for x in xs]
    # eight places; the middle is left for the shamash, so shift the right four apart
    xs = [330, 500, 670, 840, 1080, 1250, 1420, 1590]
    for x in xs:
        c.rect(x - 14, 640, x + 14, 700 if abs(x - 960) > 300 else 720, "#d4a437")
    lit = set(range(8 - n, 8))  # lit from the right, the newest light first on the left
    for i, x in enumerate(xs):
        candle(c, x, 640, 120, 34, "#e8e1cf", i in lit)
    c.rect(946, 470, 974, 560, "#d4a437")
    candle(c, 960, 560, 130, 34, "#e8e1cf", True)
    title(c, "חנוכה שמח", f"נר {names[n - 1]}", "#ffe9a8", y=935)
    return c


def tu_bishvat_1():  # a blossoming tree
    c = Canvas("#aee1f5", "#f2fbe9", "#d6f0d9")
    c.glow(300, 200, 420, "#fffbd0", 0.9)
    c.ellipse(300, 200, 90, 90, "#fff2a0")
    c.hills(780, 24, "#8fd18a", 0, 900)
    c.hills(860, 30, "#5fb35c", 400, 800)
    c.hills(960, 26, "#3f9a4a", 800, 700)
    c.poly([(930, 360), (990, 360), (1030, 840), (900, 840)], "#6b4423")
    c.poly(tube([(960, 560), (860, 470), (780, 420)], 36, 14), "#6b4423")
    c.poly(tube([(960, 540), (1080, 450), (1160, 400)], 36, 14), "#6b4423")
    rnd = random.Random(8)
    for cx, cy, r in [(960, 300, 230), (790, 380, 180), (1140, 380, 190), (880, 250, 160), (1050, 250, 160)]:
        c.ellipse(cx, cy, r, r * 0.85, "#4aa04f")
    for _ in range(90):
        a, d = rnd.uniform(0, 2 * math.pi), rnd.uniform(0, 330)
        x, y = 960 + math.cos(a) * d * 1.05, 330 + math.sin(a) * d * 0.62
        c.ellipse(x, y, 11, 11, rnd.choice(["#ffd1dc", "#ffffff", "#ffb6c8"]))
    for x, y in [(840, 400), (1090, 360), (980, 470), (900, 300), (1180, 440)]:
        c.ellipse(x, y, 17, 17, "#f08a24")
    title(c, "ט״ו בשבט", "ראש השנה לאילנות", "#1f5a2a", y=940)
    return c


def scroll(c, cx, cy, w, h):
    c.ellipse(cx - w / 2, cy, 40, h / 2 + 8, "#c9a25f")
    c.ellipse(cx + w / 2, cy, 40, h / 2 + 8, "#c9a25f")
    c.rect(cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2, "#f3e3b8")
    c.ellipse(cx - w / 2, cy, 26, h / 2, "#e4cf9a")
    c.ellipse(cx + w / 2, cy, 26, h / 2, "#e4cf9a")
    rnd = random.Random(2)
    for row in range(7):
        y = cy - h / 2 + 52 + row * ((h - 104) / 6)
        x = cx + w / 2 - 70
        while x > cx - w / 2 + 90:
            ln = rnd.randint(30, 110)
            c.rect(max(x - ln, cx - w / 2 + 70), y - 8, x, y + 8, "#5b4a2c", radius=6)
            x -= ln + rnd.randint(18, 30)
    c.rect(cx - 12, cy - h / 2 - 10, cx + 12, cy + h / 2 + 10, "#a5262c")


def purim_1():  # the megillah
    c = Canvas("#3a1d63", "#d9467a", "#8a2f7a")
    c.glow(960, 460, 620, "#ffd1a0", 0.7)
    scroll(c, 960, 480, 1000, 420)
    for x, y, col in [(300, 230, "#ffd34e"), (1620, 250, "#4ed1ff"), (400, 760, "#9cff6e"), (1540, 740, "#ff7ee6"), (210, 520, "#ffffff"), (1710, 500, "#ffd34e")]:
        for k in range(10):
            a = k * math.pi / 5
            c.line([(x, y), (x + math.cos(a) * 40, y + math.sin(a) * 40)], col, 5)
    title(c, "פורים שמח", None, "#fff4cf", y=905)
    return c


def purim_2():  # hamantaschen
    c = Canvas("#2b1b57", "#a53b8c", "#6a2c8a")
    c.glow(960, 580, 640, "#ffc7a3", 0.6)
    c.ellipse(960, 720, 700, 150, (30, 10, 40, 110))
    c.ellipse(960, 690, 700, 150, "#f4efe3")
    c.ellipse(960, 690, 600, 112, "#e8dfcc")
    for cx, cy, s, jam in [(720, 640, 130, "#7a1f2b"), (1000, 610, 150, "#2c4a8a"), (1230, 660, 125, "#c98a1a"), (850, 720, 120, "#5a2d82"), (1110, 735, 110, "#7a1f2b")]:
        tri = [(cx, cy - s), (cx + s * 0.95, cy + s * 0.6), (cx - s * 0.95, cy + s * 0.6)]
        c.poly(tri, "#d6a05a")
        inner = [(cx, cy - s * 0.52), (cx + s * 0.5, cy + s * 0.3), (cx - s * 0.5, cy + s * 0.3)]
        c.poly(inner, jam)
    title(c, "משלוח מנות", "פורים", "#fff4cf", y=905)
    return c


PICTURES = {
    "elul": [("1.png", elul_1), ("2.png", elul_2), ("3.png", elul_3)],
    "rosh-hashana": [("1.png", rosh_hashana_1), ("2.png", rosh_hashana_2)],
    "zom-gedalia": [("1.png", zom_gedalia_1)],
    "yom-kipur": [("1.png", yom_kipur_1)],
    "chanukah": [(f"{n}.png", (lambda n=n: chanukah(n))) for n in range(1, 9)],
    "tu-bishvat": [("1.png", tu_bishvat_1)],
    "purim": [("01-megila.png", purim_1), ("02-mishloach-manot.png", purim_2)],
}

README_EMPTY = """This folder has no pictures on purpose: the schedule rule "Ten days of repentance" points
here, and a folder without pictures makes the app use the next rule that matches the day, or
github.imageDir. Put pictures in it (jpg, jpeg, png or bmp) to use them from 4 to 9 Tishrei.
"""


def main():
    for folder, pictures in PICTURES.items():
        for name, make in pictures:
            make().save(OUT / folder / name)
    empty = OUT / "aseret-yemei-teshuva"
    empty.mkdir(parents=True, exist_ok=True)
    (empty / "README.txt").write_text(README_EMPTY, encoding="utf-8")


if __name__ == "__main__":
    main()
