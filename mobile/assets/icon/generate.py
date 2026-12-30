#!/usr/bin/env python3
"""Generates the Luqa app icon sources.

The mark is an isometric stack of three layers, read bottom to top:

  1. a solid base slab - the foundation everything is recorded on,
  2. a 3x3 field of week tiles - past weeks in paper, the current week raised
     in Luqa Purple, the weeks ahead left dark,
  3. an open day ring floating above - three logged blocks of time with a
     white dot marking "now" at the end of the last one.

Ink field with a soft purple halo; purple only marks the present, per
DESIGN.md.

    python3 assets/icon/generate.py
    dart run flutter_launcher_icons

Rasterising uses headless Chrome, because ImageMagick's built-in SVG renderer
drops gradients and strokes. The monochrome (themed) icon is derived from the
rasterised foreground with ImageMagick: luminance becomes alpha, so the layers
stay distinguishable when Android tints the icon.
"""
import math
import os
import shutil
import subprocess

S = 1024
HERE = os.path.dirname(os.path.abspath(__file__))

# Isometric projection: plane coords (u, v) in [-1, 1], height z in px.
# SCALE shrinks the whole mark around the canvas centre (used for the
# Android adaptive foreground, which must sit inside the 66% safe zone).
W, H, YB = 412, 238, 600

GRID = 3
TILE_STATES = ["past"] * 5 + ["now"] + ["future"] * 3
TILE_Z = (118, 152)
RING_Z = (238, 274)
RING_R = (0.52, 0.80)
RING_SEGMENTS = [(-160, -70), (-38, 18), (52, 132)]  # degrees, in the plane

DEFS = """
<linearGradient id="bg" x1="0" y1="0" x2="0.6" y2="1">
  <stop stop-color="#27233F"/><stop offset=".5" stop-color="#131218"/><stop offset="1" stop-color="#09090C"/>
</linearGradient>
<radialGradient id="halo" cx="0.5" cy="0.36" r="0.55">
  <stop stop-color="#7C5CFA" stop-opacity=".45"/><stop offset="1" stop-color="#7C5CFA" stop-opacity="0"/>
</radialGradient>
<linearGradient id="slabTop" x1="0" y1="0" x2="1" y2="1"><stop stop-color="#5A5A66"/><stop offset="1" stop-color="#3A3A44"/></linearGradient>
<linearGradient id="tileTop" x1="0" y1="0" x2="1" y2="1"><stop stop-color="#FFFFFF"/><stop offset="1" stop-color="#DCDCE4"/></linearGradient>
<linearGradient id="nowTop" x1="0" y1="0" x2="1" y2="1"><stop stop-color="#E2D9FF"/><stop offset="1" stop-color="#9A7BFF"/></linearGradient>
<linearGradient id="ringTop" x1="0" y1="0" x2="1" y2="1"><stop stop-color="#D8CCFF"/><stop offset=".55" stop-color="#A085FF"/><stop offset="1" stop-color="#7653F6"/></linearGradient>
<linearGradient id="ringSide" gradientUnits="userSpaceOnUse" x1="200" y1="0" x2="820" y2="0"><stop stop-color="#5E3DDE"/><stop offset="1" stop-color="#3A2096"/></linearGradient>
<filter id="blur"><feGaussianBlur stdDeviation="18"/></filter>
"""


def P(u, v, z):
    return S / 2 + (u - v) * W / 2, YB + (u + v) * H / 2 - z


def pts(seq):
    return " ".join(f"{x:.1f},{y:.1f}" for x, y in seq)


def box(u0, v0, u1, v1, z0, z1, top, left, right, soft):
    """Extruded rectangle; visible faces are front-left, front-right, top."""
    join = f' stroke-linejoin="round" stroke-width="{soft}"'
    faces = (
        ([P(u0, v1, z1), P(u1, v1, z1), P(u1, v1, z0), P(u0, v1, z0)], left),
        ([P(u1, v0, z1), P(u1, v1, z1), P(u1, v1, z0), P(u1, v0, z0)], right),
        ([P(u0, v0, z1), P(u1, v0, z1), P(u1, v1, z1), P(u0, v1, z1)], top),
    )
    return "".join(f'<polygon points="{pts(f)}" fill="{c}" stroke="{c}"{join}/>' for f, c in faces)


def ellipse(r, z, cu=0.0, cv=0.0, k=120):
    return [P(cu + r * math.cos(2 * math.pi * i / k), cv + r * math.sin(2 * math.pi * i / k), z)
            for i in range(k)]


def arc_segment(r0, r1, a0, a1, k=120):
    """Annulus segment with round caps, in plane coords."""
    rm, rc = (r0 + r1) / 2, (r1 - r0) / 2

    def on(r, a):
        return r * math.cos(math.radians(a)), r * math.sin(math.radians(a))

    def cap(a, start):
        t = math.radians(a)
        cx, cy = rm * math.cos(t), rm * math.sin(t)
        base = t + (math.pi if start else 0)
        return [(cx + rc * math.cos(base + math.pi * i / 30), cy + rc * math.sin(base + math.pi * i / 30))
                for i in range(1, 30)]

    outline = [on(r1, a0 + (a1 - a0) * i / k) for i in range(k + 1)]
    outline += cap(a1, start=False)
    outline += [on(r0, a1 - (a1 - a0) * i / k) for i in range(k + 1)]
    outline += cap(a0, start=True)
    return outline


COLOUR = dict(
    slab=("url(#slabTop)", "#30303A", "#22222A"),
    past=("url(#tileTop)", "#B9B9C3", "#93939E"),
    now=("url(#nowTop)", "#6F4DF0", "#5434D0"),
    future=("#34343E", "#26262E", "#1D1D24"),
    ring=("url(#ringTop)", "url(#ringSide)"),
    track=("#FFFFFF", ".14"), dot="#FFFFFF", shadows=True, knockout=0,
)

# Themed icons keep only alpha. Each layer gets its own grey so slab, tiles
# and ring stay separable once Android tints the silhouette; the "now" dot is
# black, i.e. punched out of the ring.
GREY = dict(
    slab=("#5C5C5C", "#4A4A4A", "#404040"),
    past=("#FFFFFF", "#C8C8C8", "#AAAAAA"),
    now=("#FFFFFF", "#D8D8D8", "#BDBDBD"),
    future=("#7A7A7A", "#626262", "#555555"),
    ring=("#FFFFFF", "#9C9C9C"),
    track=("#FFFFFF", "0"), dot="#000000", shadows=False, knockout=22,
)


def mark(pal=COLOUR):
    b = ""
    # 1 - base slab
    b += box(-1, -1, 1, 1, 0, 70, *pal["slab"], 34)
    shadow = [P(-.94, -.94, 70), P(.94, -.94, 70), P(.94, .94, 70), P(-.94, .94, 70)]
    if pal["shadows"]:
        b += f'<polygon points="{pts((x + 6, y + 12) for x, y in shadow)}" fill="#000" opacity=".45" filter="url(#blur)"/>'

    # 2 - week tiles, back to front
    z0, z1 = TILE_Z
    margin, gap = 0.06, 0.13
    size = (2 - 2 * margin - (GRID - 1) * gap) / GRID
    for r, c in sorted(((r, c) for r in range(GRID) for c in range(GRID)), key=lambda rc: rc[0] + rc[1]):
        u0, v0 = -1 + margin + c * (size + gap), -1 + margin + r * (size + gap)
        state = TILE_STATES[r * GRID + c]
        lift = 12 if state == "now" else 0
        b += box(u0, v0, u0 + size, v0 + size, z0, z1 + lift, *pal[state], 22)

    # 3 - open day ring
    zr0, zr1 = RING_Z
    r0, r1 = RING_R
    if pal["shadows"]:
        b += f'<polygon points="{pts((x + 6, y + 14) for x, y in ellipse(r1 - .04, z1))}" fill="#000" opacity=".30" filter="url(#blur)"/>'
    track = arc_segment(r0, r1, -179.5, 179.5)
    b += f'<polygon points="{pts(P(u, v, zr0 + 10) for u, v in track)}" fill="{pal["track"][0]}" opacity="{pal["track"][1]}"/>'

    def depth(seg):
        t = math.radians((seg[0] + seg[1]) / 2)
        return math.cos(t) + math.sin(t)

    for a0, a1 in sorted(RING_SEGMENTS, key=depth):
        poly = arc_segment(r0, r1, a0, a1)
        if pal["knockout"]:
            # Cut a gap around the ring so it doesn't merge with the tiles.
            k = pal["knockout"]
            for z in (zr0, zr1):
                b += (f'<polygon points="{pts(P(u, v, z) for u, v in poly)}" fill="#000" '
                      f'stroke="#000" stroke-width="{k}" stroke-linejoin="round"/>')
            for z in range(zr0, zr1, 2):
                b += f'<polygon points="{pts(P(u, v, z) for u, v in poly)}" fill="#000" stroke="#000" stroke-width="{k}"/>'
        for z in range(zr0, zr1, 2):
            b += f'<polygon points="{pts(P(u, v, z) for u, v in poly)}" fill="{pal["ring"][1]}"/>'
        b += f'<polygon points="{pts(P(u, v, zr1) for u, v in poly)}" fill="{pal["ring"][0]}"/>'

    now = math.radians(RING_SEGMENTS[-1][1])
    rm = (r0 + r1) / 2
    b += f'<polygon points="{pts(ellipse((r1 - r0) * .30, zr1 + 1, rm * math.cos(now), rm * math.sin(now), 60))}" fill="{pal["dot"]}"/>'
    return b


FIELD = '<rect width="1024" height="1024" fill="url(#bg)"/><rect width="1024" height="1024" fill="url(#halo)"/>'


def doc(body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{S}" height="{S}" '
            f'viewBox="0 0 {S} {S}"><defs>{DEFS}</defs>{body}</svg>')


def scaled(body, k):
    """Scale the mark around the canvas centre."""
    c = S / 2
    return f'<g transform="translate({c} {c}) scale({k}) translate({-c} {-c})">{body}</g>'


CHROME_CANDIDATES = (
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Chromium.app/Contents/MacOS/Chromium",
    "google-chrome",
    "chromium",
)


def find_chrome():
    for candidate in CHROME_CANDIDATES:
        if os.path.exists(candidate):
            return candidate
        found = shutil.which(candidate)
        if found:
            return found
    return None


def rasterise(chrome, svg_path, png_path):
    subprocess.run([
        chrome, "--headless", "--disable-gpu", "--no-first-run",
        "--force-device-scale-factor=1",
        "--default-background-color=00000000",
        "--hide-scrollbars",
        f"--window-size={S},{S}",
        f"--screenshot={png_path}",
        f"file://{svg_path}",
    ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def monochrome(foreground_png, out_png):
    """White silhouette whose alpha follows the foreground's luminance."""
    magick = shutil.which("magick")
    if magick is None:
        print("ImageMagick not found; skipping icon_monochrome.png")
        return
    subprocess.run([
        magick, foreground_png,
        "(", "-clone", "0", "-alpha", "off", "-colorspace", "Gray", "-level", "0%,100%", ")",
        "(", "-clone", "0", "-alpha", "extract", ")",
        "(", "-clone", "1", "-clone", "2", "-compose", "Multiply", "-composite", ")",
        "(", "-size", f"{S}x{S}", "xc:white", ")",
        "-delete", "0-2", "+swap",
        "-alpha", "off", "-compose", "CopyOpacity", "-composite",
        "PNG32:" + out_png,
    ], check=True)


def main():
    m = mark()
    files = {
        # iOS and legacy Android: opaque field with the mark.
        "icon_master.svg": doc(FIELD + m),
        # Android adaptive layers. flutter_launcher_icons insets the foreground
        # by 16%; the extra scale keeps the ring inside the circular mask.
        "icon_background.svg": doc(FIELD),
        "icon_foreground.svg": doc(scaled(m, 0.86)),
        # Grey source for the themed icon (not shipped directly).
        "icon_monochrome_source.svg": doc(scaled(mark(GREY), 0.86)),
    }
    chrome = find_chrome()
    if chrome is None:
        print("No Chrome or Chromium found; writing SVG only.")

    for name, svg in files.items():
        svg_path = os.path.join(HERE, name)
        with open(svg_path, "w") as fh:
            fh.write(svg)
        if chrome is None:
            print(name)
            continue
        png_path = svg_path[:-len(".svg")] + ".png"
        rasterise(chrome, svg_path, png_path)
        print(f"{name} -> {os.path.basename(png_path)}")

    if chrome is not None:
        monochrome(os.path.join(HERE, "icon_monochrome_source.png"), os.path.join(HERE, "icon_monochrome.png"))
        print("icon_monochrome_source.png -> icon_monochrome.png")


if __name__ == "__main__":
    main()
