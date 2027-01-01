#!/usr/bin/env python3
"""Recolors the app icon: the same drawing, another capsule.

    python3 design-system/icons/recolor.py

Reads Piru/Piru.icon and writes, for each color, Piru/AltIcons/Piru-<name>.icon and the picture the
picker shows of it (Piru/Resources/IconPreviews.xcassets, rendered by Icon Composer's own tool,
so it is the icon iOS draws). Pill, seam, heart, face, blush and ground are each turned to the new hue in Oklch, so every
part keeps its own lightness and its place beside the others. The build setting
ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES lists the bundles, and PiruAppIcon names them.
"""

import json
import math
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "Piru/Piru.icon"
ICONS = ROOT / "Piru/AltIcons"
PREVIEWS = ROOT / "Piru/Resources/IconPreviews.xcassets"
ICTOOL = Path(
    "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"
)

# hue: where the drawing's pink goes. pill and ground: a step in lightness and a factor on chroma.
COLORS = {
    "coral": {"hue": 38, "pill": (0.01, 1.05), "ground": (0.0, 1.0)},
    "honey": {"hue": 80, "pill": (0.09, 1.05), "ground": (0.04, 1.0)},
    "mint": {"hue": 165, "pill": (0.03, 0.85), "ground": (0.02, 0.8)},
    "sky": {"hue": 240, "pill": (0.01, 0.95), "ground": (0.02, 0.85)},
    "lilac": {"hue": 303, "pill": (0.0, 1.0), "ground": (0.0, 0.95)},
    "berry": {"hue": 358, "pill": (-0.14, 1.35), "ground": (-0.06, 1.35)},
    "midnight": {"hue": 290, "pill": (-0.13, 1.1), "ground": (-0.52, 0.75)},
    "snow": {"hue": None, "pill": (0.0, 1.0), "ground": (0.16, 0.12)},
    "founder": {"hue": 72, "pill": (0.08, 0.80), "ground": (-0.61, 0.08)},
}


def to_linear(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def to_gamma(c):
    c = min(1.0, max(0.0, c))
    return c * 12.92 if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055


def to_oklch(rgb):
    r, g, b = (to_linear(c) for c in rgb)
    long = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ** (1 / 3)
    m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ** (1 / 3)
    s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ** (1 / 3)
    a = 1.9779984951 * long - 2.4285922050 * m + 0.4505937099 * s
    bb = 0.0259040371 * long + 0.7827717662 * m - 0.8086757660 * s
    lightness = 0.2104542553 * long + 0.7936177850 * m - 0.0040720468 * s
    return lightness, math.hypot(a, bb), math.degrees(math.atan2(bb, a)) % 360


def from_oklch(lightness, chroma, hue):
    a, b = chroma * math.cos(math.radians(hue)), chroma * math.sin(math.radians(hue))
    long = (lightness + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m = (lightness - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s = (lightness - 0.0894841775 * a - 1.2914855480 * b) ** 3
    return (
        to_gamma(4.0767416621 * long - 3.3077115913 * m + 0.2309699292 * s),
        to_gamma(-1.2684380046 * long + 2.6097574011 * m - 0.3413193965 * s),
        to_gamma(-0.0041960863 * long - 0.7034186147 * m + 1.7076147010 * s),
    )


def turned(rgb, hue, step=0.0, factor=1.0):
    lightness, chroma, own = to_oklch(rgb)
    if hue is not None:
        # Each part keeps its distance from the pill's own hue.
        own = hue + ((own - PILL_HUE + 180) % 360 - 180) * 0.5
    return from_oklch(min(0.995, max(0.0, lightness + step)), chroma * factor, own)


def parse(text):
    return tuple(int(text[i : i + 2], 16) / 255 for i in (1, 3, 5))


# The hue of the drawing's pill, in Oklch degrees; each part is turned relative to it.
PILL_HUE = 4.009


def recolored(svg, color, role):
    def swap(match):
        rgb = parse(match.group(0))
        lightness, chroma, _ = to_oklch(rgb)
        # White is white, and a blush is pink on everyone: green cheeks look ill.
        if chroma < 0.004 or (role == "face" and lightness > 0.5):
            return match.group(0)
        step, factor = color["pill"] if role == "pill" and lightness < 0.9 else (0.0, 1.0)
        return "#" + "".join(
            f"{round(c * 255):02X}" for c in turned(rgb, color["hue"], step, factor)
        )

    return re.sub(r"#[0-9A-Fa-f]{6}", swap, svg)


def bundle(name, color):
    folder = ICONS / f"Piru-{name}.icon"
    shutil.copytree(SOURCE, folder)
    for role in ("pill", "heart", "face"):
        file = folder / f"Assets/{role}.svg"
        file.write_text(recolored(file.read_text(), color, role))
    icon = json.loads((folder / "icon.json").read_text())
    ends = icon["fill"]["linear-gradient"]
    step, factor = color["ground"]
    for i, end in enumerate(ends):
        rgb = tuple(float(c) for c in end.split(":")[1].split(",")[:3])
        ends[i] = (
            "display-p3:"
            + ",".join(f"{c:.5f}" for c in turned(rgb, color["hue"], step, factor))
            + ",1.00000"
        )
    (folder / "icon.json").write_text(json.dumps(icon, indent=2) + "\n")
    return folder


def preview(name, icon):
    folder = PREVIEWS / f"icon-{name}.imageset"
    folder.mkdir(parents=True)
    subprocess.run(
        [
            str(ICTOOL),
            str(icon),
            "--export-image",
            "--output-file",
            str(folder / "icon.png"),
            "--platform",
            "iOS",
        ]
        + ["--rendition", "Default", "--width", "80", "--height", "80", "--scale", "3"],
        check=True,
        capture_output=True,
    )
    images = [
        {"idiom": "universal", "scale": "1x"},
        {"idiom": "universal", "scale": "2x"},
        {"filename": "icon.png", "idiom": "universal", "scale": "3x"},
    ]
    (folder / "Contents.json").write_text(
        xcode_json({"images": images, "info": {"author": "xcode", "version": 1}})
    )


def xcode_json(contents):
    """An asset catalog's Contents.json as Xcode writes it, its empty 1x and 2x
    slots included: Xcode rewrites any other form the next time it opens the
    project, and the checkout shows the catalog as changed."""
    return json.dumps(contents, indent=2, separators=(",", " : ")) + "\n"


def main():
    selected = sys.argv[1:]
    if selected:
        ICONS.mkdir(parents=True, exist_ok=True)
        PREVIEWS.mkdir(parents=True, exist_ok=True)
        for name in selected:
            color = COLORS[name]
            shutil.rmtree(ICONS / f"Piru-{name}.icon", ignore_errors=True)
            shutil.rmtree(PREVIEWS / f"icon-{name}.imageset", ignore_errors=True)
            preview(name, bundle(name, color))
            print(name)
        return
    shutil.rmtree(ICONS, ignore_errors=True)
    shutil.rmtree(PREVIEWS, ignore_errors=True)
    ICONS.mkdir(parents=True)
    PREVIEWS.mkdir(parents=True)
    (PREVIEWS / "Contents.json").write_text(xcode_json({"info": {"author": "xcode", "version": 1}}))
    preview("piru", SOURCE)
    for name, color in COLORS.items():
        preview(name, bundle(name, color))
        print(name)


if __name__ == "__main__":
    main()
