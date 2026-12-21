#!/usr/bin/env python3
"""Builds src/podsart.js: the AirPods pop-up's drawings (2.0.4), one set per model.

All drawn from scratch as SVG at true scale (Apple's published sizes, in mm): earbuds head up
from the back, side by side; the closed case from the front; AirPods Max from the side.
Run after changing a drawing:  python3 scripts/pods-art.py
"""
import json
import math
import os

# Published sizes (apple.com/airpods/compare), mm.
# bud: (height, width), case: (height, width, depth)
SPEC = {
    "airpods1": dict(bud=(40.5, 16.5), case=(53.5, 44.3, 21.3), kind="long", lid=0.30, r=0.46, led="inside"),
    "airpods2": dict(bud=(40.5, 16.5), case=(53.5, 44.3, 21.3), kind="long", lid=0.30, r=0.46, led="front"),
    "airpods3": dict(bud=(30.8, 18.3), case=(46.4, 54.4, 21.4), kind="short", lid=0.31, r=0.40, led="front"),
    "airpods4": dict(bud=(30.2, 18.3), case=(46.2, 50.1, 21.2), kind="short", lid=0.30, r=0.40, led="front"),
    "airpods4anc": dict(bud=(30.2, 18.3), case=(46.2, 50.1, 21.2), kind="short", lid=0.30, r=0.40, led="front", speaker=True),
    "airpods5": dict(bud=(30.2, 18.3), case=(46.2, 50.1, 21.2), kind="short5", lid=0.30, r=0.40, led="front", speaker=True),
    "pro1": dict(bud=(30.9, 21.8), case=(45.2, 60.6, 21.7), kind="pro", lid=0.31, r=0.30, led="front"),
    "pro2": dict(bud=(30.9, 21.8), case=(45.2, 60.6, 21.7), kind="pro", lid=0.31, r=0.30, led="front", loop=True, speaker=True),
    "pro3": dict(bud=(30.9, 19.2), case=(47.2, 62.2, 21.8), kind="pro3", lid=0.30, r=0.33, led="front", loop=True, speaker=True),
}

DEFS = """
<linearGradient id="shell" x1="0.1" y1="0" x2="0.75" y2="1">
  <stop offset="0" stop-color="#FFFFFF"/><stop offset="0.45" stop-color="#F6F5FA"/><stop offset="0.8" stop-color="#E3E0EC"/><stop offset="1" stop-color="#CBC7D8"/>
</linearGradient>
<linearGradient id="shellV" x1="0" y1="0" x2="1" y2="0">
  <stop offset="0" stop-color="#D2CEDD"/><stop offset="0.28" stop-color="#FFFFFF"/><stop offset="0.62" stop-color="#F1EFF6"/><stop offset="1" stop-color="#C3BFD2"/>
</linearGradient>
<linearGradient id="caseBody" x1="0" y1="0" x2="1" y2="0">
  <stop offset="0" stop-color="#D9D6E3"/><stop offset="0.12" stop-color="#F7F6FB"/><stop offset="0.5" stop-color="#FFFFFF"/><stop offset="0.88" stop-color="#F2F0F7"/><stop offset="1" stop-color="#CFCBDB"/>
</linearGradient>
<linearGradient id="caseShade" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#FFFFFF" stop-opacity="0"/><stop offset="0.7" stop-color="#8E88A6" stop-opacity="0.05"/><stop offset="1" stop-color="#5E587A" stop-opacity="0.28"/>
</linearGradient>
<linearGradient id="lidInside" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#E9E7F0"/><stop offset="1" stop-color="#C9C5D6"/>
</linearGradient>
<linearGradient id="wellG" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#8F8AA3"/><stop offset="1" stop-color="#DAD7E4"/>
</linearGradient>
<radialGradient id="grille" cx="0.4" cy="0.35" r="0.75">
  <stop offset="0" stop-color="#4C4761"/><stop offset="0.6" stop-color="#25212F"/><stop offset="1" stop-color="#121018"/>
</radialGradient>
<linearGradient id="tipG" x1="0" y1="0" x2="1" y2="1">
  <stop offset="0" stop-color="#F4F3F8"/><stop offset="1" stop-color="#C9C5D5"/>
</linearGradient>
<linearGradient id="chrome" x1="0" y1="0" x2="1" y2="0">
  <stop offset="0" stop-color="#8F8C99"/><stop offset="0.35" stop-color="#F2F1F6"/><stop offset="0.6" stop-color="#B9B6C4"/><stop offset="1" stop-color="#77737F"/>
</linearGradient>
<radialGradient id="floorShadow" cx="0.5" cy="0.5" r="0.5">
  <stop offset="0" stop-color="#05030D" stop-opacity="0.55"/><stop offset="1" stop-color="#05030D" stop-opacity="0"/>
</radialGradient>
<linearGradient id="alu" x1="0" y1="0" x2="1" y2="1">
  <stop offset="0" stop-color="#E7E8EE"/><stop offset="0.5" stop-color="#C5C7D1"/><stop offset="1" stop-color="#9A9CA8"/>
</linearGradient>
<linearGradient id="mesh" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#5C5F6E"/><stop offset="1" stop-color="#3A3C47"/>
</linearGradient>
"""


def max_headphones(x, y, k, color="#E5E6EC"):
    """AirPods Max: aluminium ear cups, mesh canopy over a steel band, digital crown. (x, y) = bottom centre."""
    o = []
    # steel arms and band
    o.append('<path d="M -62 -40 C -66 -126 66 -126 62 -40" stroke="url(#chrome)" stroke-width="4.2" fill="none" stroke-linecap="round"/>')
    o.append('<path d="M -50 -92 C -36 -112 36 -112 50 -92" stroke="url(#mesh)" stroke-width="11" fill="none" stroke-linecap="round"/>')
    o.append('<path d="M -46 -95 C -32 -108 32 -108 46 -95" stroke="#FFFFFF" stroke-width="1" fill="none" opacity="0.18" stroke-dasharray="1 1.6"/>')
    # ear cups (side view: tall rounded rectangles with cushions)
    for sx in (-1, 1):
        cx = 62 * sx
        o.append(f'<rect x="{cx - 17}" y="-62" width="34" height="62" rx="15" fill="url(#alu)"/>')
        o.append(f'<rect x="{cx - (17 if sx > 0 else -9) - (0 if sx > 0 else 0)}" y="-60" width="8" height="58" rx="4" fill="#3A3C47" transform="translate({-9 * sx} 0)"/>')
        o.append(f'<path d="M {cx - 12} -54 C {cx - 14} -36 {cx - 14} -22 {cx - 10} -8" stroke="#FFFFFF" stroke-width="1.4" fill="none" opacity="0.55" stroke-linecap="round"/>')
    o.append('<rect x="70" y="-60" width="5" height="7" rx="1.5" fill="url(#chrome)"/>')
    o.append('<rect x="72" y="-48" width="3" height="9" rx="1.5" fill="url(#chrome)"/>')
    inner = "".join(o)
    shadow = f'<ellipse cx="{x:.1f}" cy="{y + 3:.1f}" rx="{90 * k:.1f}" ry="{3 * k:.1f}" fill="url(#floorShadow)"/>'
    return shadow + f'<g transform="translate({x:.1f} {y:.1f}) scale({k:.3f})">{inner}</g>'


DEFS2 = DEFS + """
<linearGradient id="stemG" x1="0" y1="0" x2="1" y2="0">
  <stop offset="0" stop-color="#D6D2E0"/><stop offset="0.22" stop-color="#FFFFFF"/><stop offset="0.55" stop-color="#F4F2F8"/><stop offset="1" stop-color="#C4C0D2"/>
</linearGradient>
<radialGradient id="headG" cx="0.42" cy="0.32" r="0.78">
  <stop offset="0" stop-color="#FFFFFF"/><stop offset="0.55" stop-color="#F5F4F9"/><stop offset="0.85" stop-color="#DEDBE7"/><stop offset="1" stop-color="#C6C2D3"/>
</radialGradient>
<linearGradient id="caseFront" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#FFFFFF"/><stop offset="0.5" stop-color="#F8F7FB"/><stop offset="1" stop-color="#E4E1EC"/>
</linearGradient>
<linearGradient id="caseSides" x1="0" y1="0" x2="1" y2="0">
  <stop offset="0" stop-color="#BDB8CB" stop-opacity="0.55"/><stop offset="0.09" stop-color="#FFFFFF" stop-opacity="0"/><stop offset="0.91" stop-color="#FFFFFF" stop-opacity="0"/><stop offset="1" stop-color="#B3AEC3" stop-opacity="0.6"/>
</linearGradient>
<linearGradient id="tipSil" x1="0" y1="0" x2="1" y2="0">
  <stop offset="0" stop-color="#C9C5D4"/><stop offset="1" stop-color="#E9E7EF"/>
</linearGradient>
"""


def _shadow(x, y, rx, k):
    return f'<ellipse cx="{x:.1f}" cy="{y + 2.5:.1f}" rx="{rx * k:.1f}" ry="{1.5 * k:.1f}" fill="url(#floorShadow)"/>'


def bud(model, x, y, k, mirror=False):
    """One earbud from the back, head up. The left one; `mirror` draws the right one.
    Its head reaches out to the left (outward) and the stem drops from its inner side."""
    s = SPEC[model]
    kind = s["kind"]
    o = []
    if kind == "long":
        # AirPods 1 / 2
        o.append('<path d="M -2.7 -27 L -2.6 -2.6 C -2.6 -1.0 -1.4 0 0 0 C 1.4 0 2.6 -1.0 2.6 -2.6 L 2.8 -27 Z" fill="url(#stemG)"/>')
        o.append('<path d="M -2.6 -2.9 L 2.6 -2.9 L 2.6 -2.4 C 2.6 -1.0 1.4 0 0 0 C -1.4 0 -2.6 -1.0 -2.6 -2.4 Z" fill="url(#chrome)"/>')
        o.append('<path d="M 3.0 -26 C 3.4 -31 3.4 -37.4 -1.4 -40.0 C -6.6 -42.4 -12.6 -38.6 -12.8 -33.0 C -13.0 -28.4 -9.6 -25.4 -5.4 -25.6 C -3.6 -25.7 -2.8 -24.8 -2.7 -23.6 L 2.8 -23.6 Z" fill="url(#headG)"/>')
        o.append('<circle cx="-9.0" cy="-33.2" r="0.95" fill="#1E1B26"/>')
        o.append('<path d="M -0.6 -38.6 L 1.4 -36.2" stroke="#2A2633" stroke-width="1.0" stroke-linecap="round"/>')
        o.append('<circle cx="1.5" cy="-24.6" r="0.32" fill="#3A3644"/>')
        o.append('<path d="M -1.2 -21 L -1.3 -4.5" stroke="#FFFFFF" stroke-width="0.9" stroke-linecap="round" opacity="0.85"/>')
        o.append('<path d="M -9.6 -38.2 C -7.6 -40.2 -3.8 -40.6 -1.6 -39.4" stroke="#FFFFFF" stroke-width="0.9" fill="none" stroke-linecap="round" opacity="0.9"/>')
        rx = 8
    elif kind in ("short", "short5"):
        # AirPods 3 / 4 / 5: shorter stem, fuller head
        o.append('<path d="M -2.8 -17.5 L -2.7 -2.4 C -2.7 -0.9 -1.5 0 0 0 C 1.5 0 2.7 -0.9 2.7 -2.4 L 2.9 -17.5 Z" fill="url(#stemG)"/>')
        o.append('<path d="M -2.7 -1.6 L 2.7 -1.6 C 2.6 -0.6 1.4 0 0 0 C -1.4 0 -2.6 -0.6 -2.7 -1.6 Z" fill="#A7A2B6"/>')
        o.append('<rect x="-1.7" y="-12.6" width="3.4" height="6.0" rx="1.4" fill="#E6E3EE"/>')
        o.append('<path d="M 3.2 -16.5 C 3.8 -22 3.8 -27.6 -1.2 -29.8 C -7.0 -32.2 -13.8 -28.4 -14.0 -22.4 C -14.2 -17.6 -10.6 -15.0 -6.4 -15.2 C -4.0 -15.3 -3.0 -14.6 -2.8 -13.6 L 3.0 -13.6 Z" fill="url(#headG)"/>')
        o.append('<ellipse cx="-9.8" cy="-22.6" rx="1.3" ry="1.7" fill="#1E1B26"/>')
        o.append('<path d="M -0.4 -28.4 L 1.8 -26.0" stroke="#2A2633" stroke-width="1.1" stroke-linecap="round"/>')
        if kind == "short5":
            o.append('<path d="M -6.2 -29.0 C -4.8 -29.8 -3.0 -30.0 -1.8 -29.8" stroke="#6E6982" stroke-width="0.6" fill="none" stroke-linecap="round"/>')
        o.append('<path d="M -1.3 -11 L -1.4 -3.4" stroke="#FFFFFF" stroke-width="0.9" stroke-linecap="round" opacity="0.85"/>')
        o.append('<path d="M -10.6 -27.8 C -8.4 -29.8 -4.4 -30.2 -1.8 -29.2" stroke="#FFFFFF" stroke-width="0.9" fill="none" stroke-linecap="round" opacity="0.9"/>')
        rx = 9
    else:
        # AirPods Pro 1 / 2 / 3: round head, ear tip showing on the outer side, vent pill
        slim = kind == "pro3"
        sw = 2.4 if slim else 2.6
        o.append(f'<path d="M -{sw} -16 L -{sw} -2.2 C -{sw} -0.8 -1.3 0 0 0 C 1.3 0 {sw} -0.8 {sw} -2.2 L {sw} -16 Z" fill="url(#stemG)"/>')
        o.append(f'<path d="M -{sw} -2.6 L {sw} -2.6 L {sw} -2.0 C {sw} -0.7 1.3 0 0 0 C -1.3 0 -{sw} -0.7 -{sw} -2.0 Z" fill="#A9A4B8"/>')
        o.append(f'<rect x="-{sw - 0.8}" y="-11.4" width="{2 * sw - 1.6}" height="6.6" rx="1.3" fill="#E6E3EE"/>')
        # ear tip, peeking out on the outer (left) side
        tw = 4.6 if slim else 5.0
        o.append(f'<ellipse cx="-9.6" cy="-22.6" rx="{tw}" ry="6.2" fill="url(#tipSil)"/>')
        o.append('<ellipse cx="-11.4" cy="-22.6" rx="2.2" ry="4.4" fill="#BEB9CB"/>')
        # head
        hr = 8.0 if slim else 8.6
        o.append(f'<path d="M 3.2 -15.6 C 4.6 -18 {hr - 3.2:.1f} -21 {hr - 3.6:.1f} -24.6 C {hr - 4.2:.1f} -29.4 -0.4 -31.6 -4.0 -30.6 C -8.4 -29.6 -10.4 -25.6 -9.6 -21.4 C -8.8 -17.6 -5.8 -15.4 -3.0 -15.0 Z" fill="url(#headG)"/>')
        # the vent (a dark pill) and the sensor
        pw = 1.9 if slim else 2.3
        o.append(f'<rect x="{-1.6 - pw / 2:.2f}" y="-27.2" width="{pw}" height="6.2" rx="{pw / 2:.2f}" fill="#1E1B26"/>')
        o.append(f'<rect x="{-1.6 - pw / 2 + 0.4:.2f}" y="-26.6" width="{pw - 0.8:.2f}" height="1.6" rx="0.4" fill="#4A4558" opacity="0.8"/>')
        o.append('<path d="M -1.4 -10.6 L -1.4 -3.4" stroke="#FFFFFF" stroke-width="0.8" stroke-linecap="round" opacity="0.85"/>')
        o.append('<path d="M -6.6 -28.6 C -4.6 -30.4 -1.0 -30.8 1.4 -29.6" stroke="#FFFFFF" stroke-width="0.9" fill="none" stroke-linecap="round" opacity="0.9"/>')
        rx = 8
    sx = -k if mirror else k
    return _shadow(x, y, rx * 0.7, k) + f'<g transform="translate({x:.1f} {y:.1f}) scale({sx:.3f} {k:.3f})">{"".join(o)}</g>'


def case(model, x, y, k, led=True):
    """The closed charging case from the front."""
    s = SPEC[model]
    H, W, D = s["case"]
    r = min(W, H) * s["r"]
    seam = -H + H * (0.26 if s["kind"] == "long" else 0.3)
    o = [f'<rect x="{-W/2:.2f}" y="{-H:.2f}" width="{W:.2f}" height="{H:.2f}" rx="{r:.2f}" fill="url(#caseFront)"/>',
         f'<rect x="{-W/2:.2f}" y="{-H:.2f}" width="{W:.2f}" height="{H:.2f}" rx="{r:.2f}" fill="url(#caseSides)"/>',
         f'<rect x="{-W/2:.2f}" y="{-H:.2f}" width="{W:.2f}" height="{H:.2f}" rx="{r:.2f}" fill="url(#caseShade)"/>']
    # seam, with the small finger notch at its middle
    inset = r * 0.02
    o.append(f'<line x1="{-W/2 + inset:.2f}" y1="{seam:.2f}" x2="{W/2 - inset:.2f}" y2="{seam:.2f}" stroke="#BCB7CA" stroke-width="0.35"/>')
    nw = W * (0.36 if s["kind"] != "long" else 0.4)
    o.append(f'<rect x="{-nw/2:.2f}" y="{seam - 0.1:.2f}" width="{nw:.2f}" height="2.4" rx="1.2" fill="#E7E4EE"/>')
    o.append(f'<path d="M {-nw/2 + 1.2:.2f} {seam + 2.3:.2f} L {nw/2 - 1.2:.2f} {seam + 2.3:.2f}" stroke="#FFFFFF" stroke-width="0.4" opacity="0.9"/>')
    o.append(f'<rect x="{-nw/2:.2f}" y="{seam - 0.1:.2f}" width="{nw:.2f}" height="2.4" rx="1.2" fill="none" stroke="#CCC8D8" stroke-width="0.25"/>')
    if s["led"] == "front" and led:
        ly = -H * 0.6
        o.append(f'<circle cx="0" cy="{ly:.2f}" r="2.2" fill="#2FB86E" opacity="0.16"/>')
        o.append(f'<circle cx="0" cy="{ly:.2f}" r="0.7" fill="#2FB86E"/>')
    if s.get("loop"):
        o.append(f'<path d="M {W/2 - 0.2:.2f} {-H * 0.36:.2f} q 2.2 0 2.2 2 q 0 2 -2.2 2" stroke="#CFCADA" stroke-width="1.0" fill="none"/>')
    # gloss
    o.append(f'<path d="M {-W/2 + 1.5:.2f} {-H + r:.2f} L {-W/2 + 1.5:.2f} {-r:.2f}" stroke="#FFFFFF" stroke-width="1.3" stroke-linecap="round" opacity="0.55"/>')
    return _shadow(x, y, W * 0.48, k) + f'<g transform="translate({x:.1f} {y:.1f}) scale({k:.3f})">{"".join(o)}</g>'


def flair(kind, accent, accent2, cx, cy):
    """The model's own effect behind the drawing (the animated part, shown at its peak)."""
    o = []
    if kind == "ripple":
        for i, rr in enumerate((48, 66, 84)):
            o.append(f'<ellipse cx="{cx}" cy="{cy+30}" rx="{rr}" ry="{rr*0.32}" fill="none" stroke="{accent}" stroke-width="1.6" opacity="{0.6 - i*0.17}"/>')
    elif kind == "orbit":
        o.append(f'<ellipse cx="{cx}" cy="{cy}" rx="130" ry="40" fill="none" stroke="{accent}" stroke-width="1" opacity="0.35" stroke-dasharray="2 6"/>')
        for ang in (20, 140, 250):
            a = math.radians(ang)
            o.append(f'<circle cx="{cx + 130*math.cos(a):.1f}" cy="{cy + 40*math.sin(a):.1f}" r="3.2" fill="{accent}"/>')
    elif kind == "waves":
        for i in range(3):
            o.append(f'<path d="M {cx-100+i*8} {cy-40+i*12} q 10 -8 20 0 t 20 0" stroke="{accent}" stroke-width="1.8" fill="none" opacity="{0.7-i*0.2}" stroke-linecap="round"/>')
            o.append(f'<path d="M {cx+60-i*8} {cy-40+i*12} q 10 -8 20 0 t 20 0" stroke="{accent}" stroke-width="1.8" fill="none" opacity="{0.7-i*0.2}" stroke-linecap="round"/>')
    elif kind == "aurora":
        o.append(f'<path d="M {cx-170} {cy+10} C {cx-80} {cy-60} {cx+40} {cy+50} {cx+170} {cy-30}" stroke="{accent}" stroke-width="16" fill="none" opacity="0.22" stroke-linecap="round"/>')
        o.append(f'<path d="M {cx-170} {cy+30} C {cx-60} {cy-20} {cx+60} {cy+60} {cx+170} {cy}" stroke="{accent2}" stroke-width="12" fill="none" opacity="0.2" stroke-linecap="round"/>')
    elif kind == "sound":
        for i, rr in enumerate((82, 91, 100)):
            for side in (-1, 1):
                x0 = cx + side * rr
                o.append(f'<path d="M {x0:.1f} {cy-4} Q {x0 + side*8:.1f} {cy+14} {x0:.1f} {cy+32}" stroke="{accent2}" stroke-width="2" fill="none" opacity="{0.75-i*0.22:.2f}" stroke-linecap="round"/>')
    elif kind == "pulse":
        o.append(f'<path d="M {cx-170} {cy-34} L {cx-60} {cy-34} L {cx-50} {cy-50} L {cx-40} {cy-18} L {cx-32} {cy-34} L {cx+170} {cy-34}" stroke="{accent}" stroke-width="2" fill="none" opacity="0.55" stroke-linejoin="round"/>')
    elif kind == "pop":
        for ang in range(0, 360, 45):
            a = math.radians(ang)
            o.append(f'<line x1="{cx+62*math.cos(a):.1f}" y1="{cy+40*math.sin(a):.1f}" x2="{cx+74*math.cos(a):.1f}" y2="{cy+48*math.sin(a):.1f}" stroke="{accent}" stroke-width="2.4" stroke-linecap="round" opacity="0.6"/>')
    elif kind == "glow":
        o.append(f'<ellipse cx="{cx}" cy="{cy + 8}" rx="96" ry="58" fill="{accent}" opacity="0.16"/>')
        o.append(f'<ellipse cx="{cx}" cy="{cy + 8}" rx="70" ry="42" fill="{accent}" opacity="0.14"/>')
    elif kind == "halo":
        o.append(f'<ellipse cx="{cx}" cy="{cy}" rx="92" ry="74" fill="none" stroke="{accent}" stroke-width="1.4" opacity="0.5"/>')
        o.append(f'<ellipse cx="{cx}" cy="{cy}" rx="104" ry="84" fill="none" stroke="{accent}" stroke-width="0.8" opacity="0.25"/>')
    elif kind == "spin":
        o.append(f'<circle cx="{cx}" cy="{cy}" r="72" fill="none" stroke="{accent}" stroke-width="1.2" opacity="0.4" stroke-dasharray="1 7"/>')
    return "\n".join(o)


# Per model: title, two accent colours, the model's own effect (see src/pods.css).
MODELS = {
    "airpods1": ("AirPods", "#CFC9EC", "#8C7CF0", "halo"),
    "airpods2": ("AirPods (2nd generation)", "#5AA9F0", "#8C7CF0", "ripple"),
    "airpods3": ("AirPods (3rd generation)", "#A78BFA", "#F8A628", "orbit"),
    "airpods4": ("AirPods 4", "#34D3A6", "#8C7CF0", "pop"),
    "airpods4_anc": ("AirPods 4 (ANC)", "#2DD4BF", "#5AA9F0", "waves"),
    "airpods5": ("AirPods 5", "#F472B6", "#5AA9F0", "aurora"),
    "pro1": ("AirPods Pro", "#F8A628", "#8C7CF0", "glow"),
    "pro2": ("AirPods Pro (2nd generation)", "#8C7CF0", "#F8A628", "sound"),
    "pro3": ("AirPods Pro 3", "#FF6B8B", "#F8A628", "pulse"),
    "max": ("AirPods Max", "#94A3B8", "#8C7CF0", "spin"),
}
# The drawing each model uses (keys of SPEC).
ART = {"airpods4_anc": "airpods4anc"}

# Layout of the card's stage (the page's SVG is 420 x 306).
W, FLOOR, GX, CX, K = 420, 206, 118, 302, 2.35
GAP, HEAD = 9 * K, 5.5 * K


def build():
    out = {}
    for key, (title, accent, accent2, fx) in MODELS.items():
        m = {"title": title, "accent": accent, "accent2": accent2, "flair": fx}
        if key == "max":
            m["case"] = max_headphones(W / 2, FLOOR, 1.0)
            m["buds"] = ""
            m["flairSvg"] = flair(fx, accent, accent2, W / 2, FLOOR - 60)
            m["rings"] = {"single": W / 2}
        else:
            spec = ART.get(key, key)
            m["buds"] = bud(spec, GX - GAP, FLOOR - 2, K) + bud(spec, GX + GAP, FLOOR - 2, K, mirror=True)
            m["case"] = case(spec, CX, FLOOR, K)
            fxx = {"ripple": CX, "sound": CX, "halo": CX, "glow": CX, "pop": CX, "waves": GX}.get(fx, W / 2)
            m["flairSvg"] = flair(fx, accent, accent2, fxx, FLOOR - 60)
            m["flairX"] = fxx
            m["rings"] = {"left": GX - GAP - HEAD, "right": GX + GAP + HEAD, "case": CX, "pair": GX}
        out[key] = m
    return out


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    data = build()
    js = (
        "// Generated by scripts/pods-art.py — edit the drawings there, then run it again.\n"
        "// AirPods pop-up art (2.0.4): drawn from scratch at true scale, one set per model.\n"
        f"export const DEFS = {json.dumps('<defs>' + DEFS2 + '</defs>', ensure_ascii=False)};\n"
        f"export const ART = {json.dumps(data, ensure_ascii=False, indent=1)};\n"
    )
    with open(os.path.join(root, "src", "podsart.js"), "w", encoding="utf-8") as f:
        f.write(js)
    print("src/podsart.js:", len(js), "bytes")


if __name__ == "__main__":
    main()
