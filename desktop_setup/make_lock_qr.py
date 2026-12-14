#!/usr/bin/env python3
"""Render the lockscreen QR code (desktop_setup/lock_qr.png) for hyprlock.

Light rounded modules on a translucent dark card, so it sits on the
blurred, darkened wallpaper like the other hyprlock widgets. The finder
eyes use the same amber as the input field's check_color.

Needs: pip install qrcode pillow
Usage: python3 make_lock_qr.py [url] [out.png]
"""
import sys
from pathlib import Path

import qrcode
from PIL import Image, ImageDraw

URL = sys.argv[1] if len(sys.argv) > 1 else "https://dorianko.ch"
OUT = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(__file__).with_name("lock_qr.png")

MODULE = 24  # px per module; hyprlock scales the image down
QUIET = 2  # quiet zone in modules (dark card keeps contrast at the edge)
SS = 4  # supersampling for smooth edges

CARD = (20, 13, 6, 150)  # translucent warm dark, tinted to the wallpaper
DOT = (242, 243, 244, 235)  # same off-white as the clock/date labels
EYE = (204, 136, 34, 255)  # hyprlock check_color amber


def render(url: str) -> Image.Image:
    """Draw the QR for `url` and return it as an RGBA image."""
    qr = qrcode.QRCode(error_correction=qrcode.constants.ERROR_CORRECT_M, border=0)
    qr.add_data(url)
    qr.make(fit=True)
    matrix = qr.get_matrix()
    n = len(matrix)

    m = MODULE * SS
    size = (n + 2 * QUIET) * m
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((0, 0, size - 1, size - 1), radius=int(2.2 * m), fill=CARD)

    def origin(r: int, c: int) -> tuple[int, int]:
        return (QUIET + c) * m, (QUIET + r) * m

    eyes = [(0, 0), (0, n - 7), (n - 7, 0)]

    def in_eye(r: int, c: int) -> bool:
        return any(er <= r < er + 7 and ec <= c < ec + 7 for er, ec in eyes)

    # data modules: dots
    pad = int(m * 0.1)
    for r, row in enumerate(matrix):
        for c, on in enumerate(row):
            if on and not in_eye(r, c):
                x, y = origin(r, c)
                d.ellipse((x + pad, y + pad, x + m - pad, y + m - pad), fill=DOT)

    # finder patterns: rounded ring + rounded center
    for er, ec in eyes:
        x, y = origin(er, ec)
        d.rounded_rectangle((x, y, x + 7 * m, y + 7 * m), radius=int(2.2 * m), fill=EYE)
        d.rounded_rectangle((x + m, y + m, x + 6 * m, y + 6 * m), radius=int(1.4 * m), fill=CARD)
        d.rounded_rectangle((x + 2 * m, y + 2 * m, x + 5 * m, y + 5 * m), radius=int(1.0 * m), fill=DOT)

    return img.resize((size // SS, size // SS), Image.LANCZOS)


if __name__ == "__main__":
    render(URL).save(OUT)
    print(f"wrote {OUT}")
