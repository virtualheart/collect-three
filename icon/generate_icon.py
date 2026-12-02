#!/usr/bin/env python3
"""Generate the Collect 3 app icon: three fanned movie papers with a gold 3.

Cinema-noir palette: midnight navy, plum, coral and amber.

Outputs:
  icon.png             512x512  general app icon / window icon
  icon_192.png         192x192  Android launcher icon (legacy)
  icon_adaptive_fg.png 432x432  Android adaptive foreground (transparent)
  icon_adaptive_bg.png 432x432  Android adaptive background
"""

import os

from PIL import Image, ImageDraw, ImageFilter, ImageFont

S = 512
SS = 4  # supersampling

GOLD_LIGHT = (255, 212, 121)
GOLD = (240, 179, 76)
GOLD_DARK = (184, 122, 38)
MIDNIGHT = (8, 10, 28)
PLUM = (36, 24, 53)
NAVY = (27, 28, 58)
CORAL = (228, 87, 61)
CORAL_LIGHT = (255, 122, 92)
CREAM = (251, 244, 228)
CREAM_EDGE = (201, 143, 90)
INK = (34, 26, 43)
RUBY = (228, 87, 61)
JADE = (95, 214, 163)

FONT_PATHS = [
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/dejavu/DejaVuSans-Bold.ttf",
]


def font(size):
    for path in FONT_PATHS:
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default()


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def gradient(size, top, bottom):
    img = Image.new("RGB", (1, size), top)
    px = img.load()
    for y in range(size):
        px[0, y] = lerp(top, bottom, y / max(1, size - 1))
    return img.resize((size, size))


def rounded_mask(size, radius):
    mask = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(mask)
    d.rounded_rectangle([0, 0, size - 1, size - 1], radius=radius, fill=255)
    return mask


def make_card(w, h, numeral):
    """A single cream movie paper with a clapper, big numeral and film strip."""
    pad = 8
    img = Image.new("RGBA", (w + pad * 2, h + pad * 2), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    x0, y0 = pad, pad
    x1, y1 = pad + w, pad + h

    # Drop shadow.
    shadow = Image.new("RGBA", img.size, (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle([x0 + 4, y0 + 8, x1 + 4, y1 + 8], radius=22, fill=(0, 0, 0, 90))
    shadow = shadow.filter(ImageFilter.GaussianBlur(10))
    img = Image.alpha_composite(img, shadow)
    d = ImageDraw.Draw(img)

    # Card body + edge.
    d.rounded_rectangle([x0, y0, x1, y1], radius=22, fill=CREAM)
    d.rounded_rectangle([x0, y0, x1, y1], radius=22, outline=CREAM_EDGE, width=5)
    d.rounded_rectangle([x0 + 9, y0 + 9, x1 - 9, y1 - 9], radius=15, outline=(224, 206, 166), width=2)

    # Top clapperboard stripe.
    stripe_h = h * 0.14
    d.rounded_rectangle(
        [x0 + 18, y0 + 18, x1 - 18, y0 + 18 + stripe_h],
        radius=8,
        fill=CORAL,
    )
    teeth = 4
    tooth_w = (x1 - x0 - 36) / (teeth * 2 - 1)
    for i in range(teeth):
        tx = x0 + 18 + i * tooth_w * 2
        d.polygon(
            [
                (tx, y0 + 18 + stripe_h),
                (tx + tooth_w, y0 + 18 + stripe_h),
                (tx + tooth_w * 0.6, y0 + 18),
                (tx - tooth_w * 0.4, y0 + 18),
            ],
            fill=GOLD,
        )

    # Big numeral.
    f = font(int(h * 0.46))
    text = numeral
    box = d.textbbox((0, 0), text, font=f)
    tw = box[2] - box[0]
    th = box[3] - box[1]
    cx = (x0 + x1) / 2
    cy = y0 + stripe_h + 24 + (y1 - y0 - stripe_h - 24) * 0.46
    d.text((cx - tw / 2 - box[0], cy - th / 2 - box[1]), text, font=f, fill=INK)

    # Film strip along the bottom: three little frames.
    strip_y = y1 - 54
    frame_w = (x1 - x0 - 56) / 3
    for i in range(3):
        fx = x0 + 22 + i * frame_w
        d.rounded_rectangle(
            [fx, strip_y, fx + frame_w - 10, strip_y + 28],
            radius=5,
            fill=GOLD if i == 1 else GOLD_LIGHT,
            outline=CREAM_EDGE,
            width=2,
        )

    return img


def paste_rotated(base, card, center, angle):
    rotated = card.rotate(angle, expand=True, resample=Image.BICUBIC)
    x = int(center[0] - rotated.width / 2)
    y = int(center[1] - rotated.height / 2)
    base.alpha_composite(rotated, (x, y))


def draw_cards(canvas, scale=1.0):
    big = canvas.width
    w = big * 0.36 * scale
    h = big * 0.47 * scale
    card_back = make_card(int(w), int(h), "")
    card_front = make_card(int(w), int(h), "3")

    cx = big * 0.5
    cy = big * 0.52

    paste_rotated(canvas, card_back, (cx - w * 0.42, cy + h * 0.04), 18)
    paste_rotated(canvas, card_back, (cx + w * 0.42, cy + h * 0.04), -18)
    paste_rotated(canvas, card_front, (cx, cy), -4)


def build_main(size):
    big = size * SS
    img = gradient(big, NAVY, PLUM).convert("RGBA")

    # Soft warm glow behind the papers.
    glow = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([big * 0.14, big * 0.12, big * 0.86, big * 0.84], fill=(107, 53, 85, 70))
    glow = glow.filter(ImageFilter.GaussianBlur(big * 0.07))
    img = Image.alpha_composite(img, glow)

    # Gold double frame.
    inset = big * 0.055
    d = ImageDraw.Draw(img)
    d.rounded_rectangle(
        [inset, inset, big - inset, big - inset],
        radius=big * 0.20,
        outline=CORAL,
        width=int(big * 0.018),
    )
    d.rounded_rectangle(
        [inset + big * 0.016, inset + big * 0.016, big - inset - big * 0.016, big - inset - big * 0.016],
        radius=big * 0.185,
        outline=GOLD,
        width=int(big * 0.009),
    )

    draw_cards(img, 0.92)

    img = img.resize((size, size), Image.LANCZOS)
    img.putalpha(rounded_mask(size, int(size * 0.22)))
    return img


def build_foreground(size):
    big = size * SS
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    draw_cards(img, 0.78)
    return img.resize((size, size), Image.LANCZOS)


def build_background(size):
    big = size * SS
    img = gradient(big, NAVY, PLUM).convert("RGBA")
    d = ImageDraw.Draw(img)
    d.ellipse([big * 0.18, big * 0.18, big * 0.82, big * 0.82], fill=(59, 44, 92, 255))
    return img.resize((size, size), Image.LANCZOS)


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    os.chdir(here)
    build_main(512).save("icon.png")
    build_main(192).save("icon_192.png")
    build_foreground(432).save("icon_adaptive_fg.png")
    build_background(432).save("icon_adaptive_bg.png")
    print("Wrote icon.png, icon_192.png, icon_adaptive_fg.png, icon_adaptive_bg.png")


if __name__ == "__main__":
    main()
