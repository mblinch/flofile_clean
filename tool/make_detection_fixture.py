"""Draws the tiny jersey-detection fixture frames (test/fixtures/detection).

Run from the repo root:  python3 tool/make_detection_fixture.py
Needs Pillow and exiftool. Players and teams are made up.
"""
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

OUT = Path("test/fixtures/detection/2026-01-01_LKF-HCO_NHL")
FONT = "/System/Library/Fonts/Supplemental/Arial Black.ttf"
W, H = 1200, 800


def player(draw, cx, fabric, ink, number, name):
    """Back view: head, shoulders, nameplate and a big number."""
    top = 170
    draw.ellipse([cx - 55, top - 120, cx + 55, top - 10], fill=(60, 50, 45))
    draw.rounded_rectangle([cx - 210, top, cx + 210, H - 40], 46, fill=fabric)
    name_font = ImageFont.truetype(FONT, 46)
    num_font = ImageFont.truetype(FONT, 300)
    draw.text((cx, top + 62), name, font=name_font, fill=ink, anchor="mm")
    draw.text((cx, top + 290), number, font=num_font, fill=ink, anchor="mm")


def frame(name, players, personality):
    img = Image.new("RGB", (W, H), (214, 224, 232))
    draw = ImageDraw.Draw(img)
    draw.rectangle([0, 0, W, 90], fill=(120, 130, 140))
    for p in players:
        player(draw, *p)
    path = OUT / name
    img.save(path, "JPEG", quality=82)
    args = ["exiftool", "-q", "-overwrite_original"]
    if personality:
        args.append(f"-XMP-getty:Personality={personality}")
    args.append(str(path))
    if personality:
        subprocess.run(args, check=True)


DARK, LIGHT = (18, 34, 78), (244, 244, 240)
WHITE, NAVY = (250, 250, 250), (18, 34, 78)

OUT.mkdir(parents=True, exist_ok=True)
frame("001_home34.jpg", [(600, DARK, WHITE, "34", "STONE")], "Alex Stone")
frame("002_visitor12.jpg", [(600, LIGHT, NAVY, "12", "CARTER")],
      "Ben Carter;Pat Quinn")
frame("003_two_home.jpg",
      [(320, DARK, WHITE, "29", "COTE"), (880, DARK, WHITE, "8", "REILLY")],
      "MARC-ANDRE COTE;Tom Reilly")
frame("004_crowd.jpg", [], "")
sys.exit(0)
