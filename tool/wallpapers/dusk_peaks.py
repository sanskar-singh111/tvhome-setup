#!/usr/bin/env python3
"""The picture in assets/themes/dusk-peaks/wallpaper.jpg (1280x720 units): layered peaks, the sun low behind them.

    python3 -I tool/wallpapers/dusk_peaks.py out.svg     # an SVG, to look at
    python3 -I tool/wallpapers/dusk_peaks.py out.json    # the shapes and colours, for render_wallpaper.dart

The shapes are CleanYourTV's 01-dusk-peaks (tools/scenes_wallpapers.py by Manas Arora, MIT, Copyright (c) 2026
Gathin): the same ridge function and seeds, so the mountains are identical. Only the colours are ours: a navy sky
fading to a warm amber sunset at the horizon, blue-grey mountain layers and a dark navy foreground, with no purple or
pink. The lower third stays dark for the dock and the text.

The JPEG is drawn by tool/wallpapers/render_wallpaper.dart from the JSON at 1920x1080, with a light grain so the
sky doesn't band, then saved at quality 86. tool/wallpapers/make.sh runs all of it.
"""
import json
import math
import random
import sys

W, H = 1280, 720


def grad(gid, stops):
    s = "".join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in stops)
    return f'<linearGradient id="{gid}" x1="0" y1="0" x2="0" y2="1">{s}</linearGradient>'


def radial(gid, color, inner=1.0, mid=0.35):
    return (f'<radialGradient id="{gid}"><stop offset="0" stop-color="{color}" stop-opacity="{inner}"/>'
            f'<stop offset=".4" stop-color="{color}" stop-opacity="{mid}"/>'
            f'<stop offset="1" stop-color="{color}" stop-opacity="0"/></radialGradient>')


def ridge(seed, base, amp, rough=1.0, step=8, freq=1.0):
    """A mountain line: summed sines, rougher with a higher rough. Unchanged from scenes_wallpapers.py."""
    rnd = random.Random(seed)
    phases = [rnd.uniform(0, 6.28) for _ in range(5)]
    pts = []
    for x in range(-step, W + 2 * step, step):
        y = base
        for k, ph in enumerate(phases):
            f = freq * (k + 1) ** 1.6 / 900.0
            y -= amp / (k + 1) ** rough * math.sin(x * f * 6.28 + ph)
        y += rnd.uniform(-1.5, 1.5) * rough
        pts.append(f"{x},{y:.1f}")
    return "M" + " L".join(pts) + f" L{W + 2 * step},{H} L{-step},{H} Z"


SKY = [(0, "#0a1430"), (.36, "#16294d"), (.56, "#3d4f6e"), (.68, "#a8743f"), (.76, "#e0a052"), (.84, "#f4c27a")]
SUN = dict(cx=905, cy=455, r=230, color="#ffd08a")
# seed, base, amp, rough, colour, opacity: far to near
RIDGES = [(3, 470, 70, 1.1, "#7c8aa3", .75), (7, 520, 85, 1.0, "#4d5b76", 1), (11, 585, 70, 1.2, "#2a364f", 1),
          (19, 650, 55, 1.4, "#0f172a", 1)]


def points(seed, base, amp, rough):
    """The ridge's outline as [x, y] pairs, closed along the bottom edge."""
    d = ridge(seed, base, amp, rough)
    return [[float(v) for v in p.split(",")] for p in d[1:-2].replace(" L", " ").split()]


def as_json():
    return json.dumps({"width": W, "height": H, "sky": SKY, "sun": SUN,
                       "ridges": [{"points": points(s, b, a, r), "color": c, "opacity": o}
                                  for s, b, a, r, c, o in RIDGES]})


def dusk_peaks():
    d = grad("sky", [(0, "#0a1430"), (.36, "#16294d"), (.56, "#3d4f6e"), (.68, "#a8743f"), (.76, "#e0a052"),
                     (.84, "#f4c27a")]) + radial("sun", "#ffd08a")
    b = ('<rect width="1280" height="720" fill="url(#sky)"/><circle cx="905" cy="455" r="230" fill="url(#sun)"/>'
         f'<path d="{ridge(3, 470, 70, 1.1)}" fill="#7c8aa3" opacity=".75"/>'
         f'<path d="{ridge(7, 520, 85)}" fill="#4d5b76"/>'
         f'<path d="{ridge(11, 585, 70, 1.2)}" fill="#2a364f"/><path d="{ridge(19, 650, 55, 1.4)}" fill="#0f172a"/>')
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">'
            f'<defs>{d}</defs>{b}</svg>')


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    with open(sys.argv[1], "w") as f:
        f.write(as_json() if sys.argv[1].endswith(".json") else dusk_peaks())
