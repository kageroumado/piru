"""Writes Piru Pro's custom symbol, Shared/Assets.xcassets/piru.pro.symbolset: Piru's
capsule, the top half filled with the heart cut out, the bottom half an outline.

    python3 design-system/icons/piru_pro_symbol.py Shared/Assets.xcassets/piru.pro.symbolset/piru.pro.svg
"""

import sys
from pathlib import Path

K = 0.5523  # quarter-circle bezier constant


def f(v):
    return f"{v:.3f}".rstrip("0").rstrip(".")


def glyph(t, gap, hw, ox=3.0):
    W, R = 44.0, 22.0
    top, bottom, mid = -82.0, 8.0, -37.0
    a, b = mid - gap / 2, mid + gap / 2  # top half's lower edge, bottom half's upper edge

    def X(x):
        return ox + x

    kr = K * R
    # Top half, clockwise on screen.
    p1 = [
        f"M{f(X(0))} {f(a)}",
        f"L{f(X(0))} {f(top + R)}",
        f"C{f(X(0))} {f(top + R - kr)} {f(X(R - kr))} {f(top)} {f(X(R))} {f(top)}",
        f"C{f(X(R + kr))} {f(top)} {f(X(W))} {f(top + R - kr)} {f(X(W))} {f(top + R)}",
        f"L{f(X(W))} {f(a)}Z",
    ]
    # Heart, counterclockwise, so it cuts through.
    hh = hw * 0.9
    cx, cy = 22.0, -59.0

    def hx(u):
        return X(cx - hw / 2 + u * hw)

    def hy(v):
        return cy - hh / 2 + v * hh

    pts = "M0.5,0.95 C0.8,0.72 1,0.52 1,0.3 C1,0.13 0.87,0 0.71,0 C0.62,0 0.54,0.05 0.5,0.14 C0.46,0.05 0.38,0 0.29,0 C0.13,0 0,0.13 0,0.3 C0,0.52 0.2,0.72 0.5,0.95"
    out = []
    for tok in pts.split():
        cmd = ""
        if tok[0].isalpha():
            cmd, tok = tok[0], tok[1:]
        u, v = map(float, tok.split(","))
        out.append(f"{cmd}{f(hx(u))} {f(hy(v))}")
    p1.append(" ".join(out) + "Z")
    # Bottom half: outer clockwise, inner counterclockwise.
    low = bottom - R
    ri = R - t
    kri = K * ri
    p2 = [
        f"M{f(X(0))} {f(b)}",
        f"L{f(X(W))} {f(b)}",
        f"L{f(X(W))} {f(low)}",
        f"C{f(X(W))} {f(low + kr)} {f(X(R + kr))} {f(bottom)} {f(X(R))} {f(bottom)}",
        f"C{f(X(R - kr))} {f(bottom)} {f(X(0))} {f(low + kr)} {f(X(0))} {f(low)}Z",
        f"M{f(X(t))} {f(b + t)}",
        f"L{f(X(t))} {f(low)}",
        f"C{f(X(t))} {f(low + kri)} {f(X(R - kri))} {f(bottom - t)} {f(X(R))} {f(bottom - t)}",
        f"C{f(X(R + kri))} {f(bottom - t)} {f(X(W - t))} {f(low + kri)} {f(X(W - t))} {f(low)}",
        f"L{f(X(W - t))} {f(b + t)}Z",
    ]
    return "".join(p1), "".join(p2), ox * 2 + W


MASTERS = {  # weight: (outline, gap, heart width, x of the group, baseline y)
    "Ultralight-M": (2.6, 4.4, 23.0, 515.84, 1126),
    "Regular-M": (6.2, 6.0, 20.0, 1403.07, 1126),
    "Black-M": (10.4, 7.6, 16.0, 2881.72, 1126),
}


def svg():
    guides, symbols = [], []
    for name, (t, gap, hw, x, y) in MASTERS.items():
        p1, p2, adv = glyph(t, gap, hw)
        symbols.append(
            f'  <g id="{name}" transform="matrix(1 0 0 1 {x} {y})">\n'
            f'   <path class="monochrome-0 hierarchical-0:primary" d="{p1}"/>\n'
            f'   <path class="monochrome-1 hierarchical-1:secondary" d="{p2}"/>\n'
            "  </g>"
        )
        weight = name.split("-")[0]
        guides.append(
            f'  <line id="left-margin-{weight}-M" style="fill:none;stroke:#FF3B30;stroke-width:0.5;opacity:1.0;" x1="{x}" x2="{x}" y1="1030.79" y2="1150.12"/>\n'
            f'  <line id="right-margin-{weight}-M" style="fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;" x1="{f(x + adv)}" x2="{f(x + adv)}" y1="1030.79" y2="1150.12"/>'
        )
    h_ref = '<path d="M0 0L4 0L4-70.459L0-70.459Z"/>'
    lines = "\n".join(
        f'  <g id="H-reference" style="fill:#27AAE1;stroke:none;" transform="matrix(1 0 0 1 339 {by})">{h_ref}</g>\n'
        f'  <line id="Baseline-{s}" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="{by}" y2="{by}"/>\n'
        f'  <line id="Capline-{s}" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="{f(by - 70.459)}" y2="{f(by - 70.459)}"/>'
        for s, by in (("S", 696), ("M", 1126), ("L", 1556))
    )
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
<svg version="1.1" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 3300 2200">
 <!--template writer version: "138.0.0"-->
 <style>.monochrome-0 {{-sfsymbols-motion-group:0}}
.monochrome-1 {{-sfsymbols-motion-group:1}}
.hierarchical-0:primary {{-sfsymbols-motion-group:0}}
.hierarchical-1:secondary {{-sfsymbols-motion-group:1}}
</style>
 <g id="Notes">
  <text style="stroke:none;fill:black;font-family:sans-serif;font-size:13;" transform="matrix(1 0 0 1 263 1933)">Template v.7.0</text>
  <text style="stroke:none;fill:black;font-family:sans-serif;font-size:13;" transform="matrix(1 0 0 1 263 1951)">Piru Pro</text>
 </g>
 <g id="Guides">
{lines}
{chr(10).join(guides)}
 </g>
 <g id="Symbols">
{chr(10).join(symbols)}
 </g>
</svg>
"""


Path(sys.argv[1]).write_text(svg())
