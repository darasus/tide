"""Draws assets/banner.svg, the README banner: the Tide window as Liquid Glass over the icon's waves.

Run from the repository root after changing the icon or the app's look:

    python3 scripts/banner.py

The window mirrors the app's dark theme (colours from src/design.rs).
"""
from pathlib import Path
import base64, os, subprocess, tempfile

W, H = 1280, 720
FONT = "-apple-system, BlinkMacSystemFont, 'SF Pro Display', 'SF Pro Text', 'Segoe UI', Roboto, Helvetica, Arial, sans-serif"
with tempfile.TemporaryDirectory() as tmp:
    small = os.path.join(tmp, "icon.png")
    subprocess.run(["sips", "-Z", "264", "assets/icon.png", "--out", small], check=True, capture_output=True)
    icon = base64.b64encode(open(small, "rb").read()).decode()

# Window, in the app's own logical pixels, drawn scaled up.
S = 1
WX, WY, WW, WH = 526, 84, 700, 552
RAD = 18

DL = ("#1680ff", "#64bdff")
SD = ("#11b18c", "#54e6bd")
PA = ("#8c9aae", "#b7c4d7")

rows = [
    ("Tears of Steel.mkv", "63%", DL, 0.63, "345 MB of 545 MB  ·  24s left  ·  ↓ 8.4 MB/s  ·  18 peers",
     "pause", "#9052f4", "M3 3h18v18H3ZM7 3v18M17 3v18M3 9h4M3 15h4M17 9h4M17 15h4M7 12h10"),
    ("Sintel", "↑ Seeding", SD, 1.0, "123 MB  ·  ↑ 640 KB/s  ·  4 peers",
     "pause", "#288bfc", "M2 5h7l3 2h10v13H2ZM2 10h20"),
    ("Cosmos Laundromat.zip", "Paused · 28%", PA, 0.28, "61 MB of 220 MB",
     "play", "#f49528", "M3 7l9-4 9 4v10l-9 4-9-4ZM3 7l9 4 9-4M12 11v10M8 5l9 4v4"),
]


def waves():
    # Three bands like the icon's, darker towards the front.
    out = []
    bands = [
        (440, 40, ("#7fd6ff", "#3d9bff"), 0.95),
        (530, 46, ("#2e86ff", "#1554d6"), 1.0),
        (625, 50, ("#1146c8", "#061f66"), 1.0),
    ]
    for i, (y, amp, (c1, c2), op) in enumerate(bands):
        p = f"M0 {y} "
        x = 0
        step = 320
        up = i % 2 == 0
        while x < W + step:
            cy = y - amp if up else y + amp
            p += f"Q {x + step / 2} {cy} {x + step} {y} "
            x += step
            up = not up
        p += f"L {x} {H} L 0 {H} Z"
        out.append(
            f'<linearGradient id="w{i}" x1="0" y1="{y - amp}" x2="0" y2="{H}" gradientUnits="userSpaceOnUse">'
            f'<stop offset="0" stop-color="{c1}"/><stop offset="1" stop-color="{c2}"/></linearGradient>'
        )
        out.append(f'<path d="{p}" fill="url(#w{i})" opacity="{op}"/>')
        # crest highlight
        crest = p.split(" L ")[0]
        out.append(f'<path d="{crest}" fill="none" stroke="#ffffff" stroke-opacity="0.35" stroke-width="3"/>')
    return out


def button(kind, x, y, op):
    c = f'stroke="#ffffff" stroke-opacity="{op}" stroke-width="1.6" stroke-linecap="round" fill="none"'
    if kind == "pause":
        return (f'<rect x="{x - 3.5}" y="{y - 4.5}" width="2.4" height="9" rx="1" fill="#fff" fill-opacity="{op}"/>'
                f'<rect x="{x + 1.1}" y="{y - 4.5}" width="2.4" height="9" rx="1" fill="#fff" fill-opacity="{op}"/>')
    if kind == "play":
        return f'<path d="M{x - 3} {y - 5} L{x + 5} {y} L{x - 3} {y + 5} Z" fill="#fff" fill-opacity="{op}"/>'
    if kind == "reveal":
        return f'<path d="M{x+3} {y-1}a4.5 4.5 0 1 1-9 0 4.5 4.5 0 1 1 9 0M{x+2} {y+2}l4 4" {c}/>'
    if kind == "remove":
        return f'<path d="M{x - 4} {y - 4} L{x + 4} {y + 4} M{x + 4} {y - 4} L{x - 4} {y + 4}" {c}/>'


def window_content():
    o = []
    def label(x, y, text, size=13, weight=500, color="#f6f9ff", anchor="start"):
        o.append(f'<text x="{x}" y="{y}" text-anchor="{anchor}" font-size="{size}" font-weight="{weight}" fill="{color}">{text}</text>')

    def surface(x, y, w, h, color="url(#card)", radius=18):
        o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{radius}" fill="{color}" stroke="#fff" stroke-opacity="0.13"/>')

    for i, col in enumerate(["#ff5f57", "#febc2e", "#28c840"]):
        o.append(f'<circle cx="{27 + i * 22}" cy="31" r="7" fill="{col}"/>')
    label(94, 37, "Tide", 17, 700)
    surface(357, 14, 134, 34, "#097fff")
    surface(499, 14, 84, 34)
    surface(591, 14, 89, 34)
    label(397, 36, "Paste Magnet")
    label(536, 36, "Open")
    o.append('<g fill="none" stroke="#fff" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">'
             '<path d="M377 33l5-5m-4-1 2-2a4 4 0 0 1 6 6l-2 2m-3 2-2 2a4 4 0 0 1-6-6l2-2"/>'
             '<path d="M523 38h-8V24h7l4 4v3m-4-7v4h4m-3 7h6m-3-3v6"/>'
             '<path d="M604 25h6l2 2h8v10h-16Zm0 5h16M636 24v14"/>'
             '<circle cx="658" cy="31" r="7" stroke-width="4" stroke-dasharray="3 2.5"/>'
             '<circle cx="658" cy="31" r="5.5"/></g>')

    surface(20, 62, 660, 86)
    o.append('<path d="M350 82v46" stroke="#fff" opacity=".18"/>')
    for x, name, arrow, rate, color, history in [
        (40, "Download", "↓", "8.4 MB/s", DL[1], [6, 8, 7, 17, 13, 19, 16, 26, 19, 17, 21, 12, 14, 24, 21, 30]),
        (370, "Upload", "↑", "640 KB/s", SD[1], [3, 7, 4, 9, 8, 15, 6, 4, 13, 16, 23, 12, 17, 22, 16, 19]),
    ]:
        o.append(f'<circle cx="{x+18}" cy="105" r="18" fill="{color}" fill-opacity=".16"/>')
        label(x+18, 112, arrow, 21, 700, color, "middle")
        label(x+46, 99, name, 12, 500, "#b7c4d7")
        label(x+46, 122, rate, 20, 600)
        path = f"M{x+148} {123-history[0]}"
        for i, h in enumerate(history[1:]):
            mid = x + 153 + i*10
            path += f" C{mid} {123-history[i]} {mid} {123-h} {mid+5} {123-h}"
        o.append(f'<path d="{path}V124H{x+148}Z" fill="{color}" opacity=".15"/>'
                 f'<path d="{path}" fill="none" stroke="{color}" stroke-width="2"/>'
                 f'<circle cx="{x+298}" cy="{123-history[-1]}" r="3" fill="{color}"/>')

    label(22, 184, "Transfers", 18, 600)
    surface(115, 167, 22, 21, "#3b4b60")
    label(126, 182, str(len(rows)), 12, 600, "#dbe6f5", "middle")
    surface(384, 163, 294, 30, "#344157")
    surface(386, 165, 42, 26, "#59657a")
    for x, title in [(407, "All"), (483, "Downloading"), (570, "Seeding"), (641, "Paused")]:
        label(x, 182, title, 12, 500, "#fff" if title == "All" else "#c0ccdf", "middle")

    for i, (name, status, (start, end), progress, meta, toggle, tile, symbol) in enumerate(rows):
        y = 208 + 105*i
        surface(20, y, 660, 95)
        surface(37, y+26, 42, 42, tile, 11)
        o.append(f'<path transform="translate(46 {y+35})" d="{symbol}" stroke="#fff" stroke-width="1.8" stroke-linejoin="round" fill="none"/>')
        label(93, y+32, name, 14, 600)
        label(560, y+32, status, 12, 600, end, "end")
        o.append(f'<linearGradient id="bar{i}"><stop stop-color="{start}"/><stop offset="1" stop-color="{end}"/></linearGradient>'
                 f'<rect x="93" y="{y+46}" width="467" height="5" rx="2.5" fill="#d0e4ff" fill-opacity=".13"/>'
                 f'<rect x="93" y="{y+46}" width="{467*progress:.1f}" height="5" rx="2.5" fill="url(#bar{i})"/>')
        label(93, y+74, meta, 12, 400, "#b7c4d7")
        o.append(f'<circle cx="590" cy="{y+47}" r="15" fill="#fff" fill-opacity=".10"/>')
        for j, kind in enumerate([toggle, "reveal", "remove"]):
            o.append(button(kind, 590+j*32, y+47, 0.75))
    return o


ww, wh = WW * S, WH * S
parts = [f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 {W} {H}" width="{W}" height="{H}" font-family="{FONT}">']
parts.append("<defs>")
parts.append(f'<clipPath id="frame"><rect width="{W}" height="{H}" rx="28"/></clipPath>')
parts.append(f'<clipPath id="win"><rect x="{WX}" y="{WY}" width="{ww}" height="{wh}" rx="{RAD * S}"/></clipPath>')
parts.append('<linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2f7bff"/><stop offset="0.45" stop-color="#56b8ff"/><stop offset="1" stop-color="#9fe4ff"/></linearGradient>')
parts.append('<radialGradient id="blob1"><stop offset="0" stop-color="#b9f2ff" stop-opacity="0.9"/><stop offset="1" stop-color="#b9f2ff" stop-opacity="0"/></radialGradient>')
parts.append('<radialGradient id="blob2"><stop offset="0" stop-color="#8a7dff" stop-opacity="0.75"/><stop offset="1" stop-color="#8a7dff" stop-opacity="0"/></radialGradient>')
parts.append('<radialGradient id="blob3"><stop offset="0" stop-color="#3cf0d0" stop-opacity="0.6"/><stop offset="1" stop-color="#3cf0d0" stop-opacity="0"/></radialGradient>')
parts.append('<filter id="backdrop" x="-10%" y="-10%" width="120%" height="120%"><feGaussianBlur stdDeviation="22"/><feColorMatrix type="saturate" values="1.5"/></filter>')
parts.append('<filter id="shadow" x="-20%" y="-20%" width="140%" height="150%"><feDropShadow dx="0" dy="28" stdDeviation="30" flood-color="#021040" flood-opacity="0.55"/></filter>')
parts.append('<linearGradient id="card" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.12"/><stop offset="1" stop-color="#fff" stop-opacity="0.04"/></linearGradient>')
parts.append(f'<linearGradient id="tint" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#131b29" stop-opacity="0.92"/><stop offset="1" stop-color="#061631" stop-opacity="0.84"/></linearGradient>')
parts.append(f'<linearGradient id="window-rim" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.75"/><stop offset="0.35" stop-color="#fff" stop-opacity="0.10"/><stop offset="0.7" stop-color="#fff" stop-opacity="0.06"/><stop offset="1" stop-color="#fff" stop-opacity="0.45"/></linearGradient>')
parts.append(f'<linearGradient id="sheen" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.04"/><stop offset="0.18" stop-color="#fff" stop-opacity="0.03"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>')
parts.append('<linearGradient id="pill" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.30"/><stop offset="1" stop-color="#fff" stop-opacity="0.12"/></linearGradient>')
parts.append('<linearGradient id="shade"><stop stop-color="#021878" stop-opacity=".58"/><stop offset=".68" stop-color="#0045a8" stop-opacity="0"/></linearGradient>')
parts.append("</defs>")

parts.append('<g clip-path="url(#frame)">')
# scene
parts.append('<g id="scene">')
parts.append(f'<rect width="{W}" height="{H}" fill="url(#sky)"/>')
parts.append('<circle cx="1120" cy="90" r="360" fill="url(#blob1)"/>')
parts.append('<circle cx="760" cy="300" r="300" fill="url(#blob2)"/>')
parts.append('<circle cx="180" cy="120" r="280" fill="url(#blob3)"/>')
parts += waves()
parts.append(f'<rect width="{W}" height="{H}" fill="url(#shade)"/>')
parts.append("</g>")

# left: icon, name, tagline, pills
parts.append(f'<image x="92" y="150" width="132" height="132" href="data:image/png;base64,{icon}" xlink:href="data:image/png;base64,{icon}"/>')
parts.append('<text x="96" y="380" font-size="92" font-weight="800" letter-spacing="-2" fill="#fff">Tide</text>')
parts.append('<text x="98" y="432" font-size="29" font-weight="500" fill="#fff" fill-opacity="0.92">A small, fast torrent client</text>')
parts.append('<text x="98" y="470" font-size="29" font-weight="500" fill="#fff" fill-opacity="0.92">for macOS.</text>')
x = 98
for label in ["Native", "macOS 13+", "Liquid Glass"]:
    w = 26 + len(label) * 10.6
    parts.append(f'<g><rect x="{x}" y="506" width="{w:.0f}" height="40" rx="20" fill="url(#pill)" stroke="#fff" stroke-opacity="0.55"/>'
                 f'<text x="{x + w / 2:.0f}" y="532" font-size="17" font-weight="600" text-anchor="middle" fill="#fff">{label}</text></g>')
    x += w + 10

# window: shadow, backdrop blur, tint, sheen, rim
parts.append(f'<rect x="{WX}" y="{WY}" width="{ww}" height="{wh}" rx="{RAD * S}" fill="#0b2a6e" filter="url(#shadow)"/>')
parts.append(f'<g clip-path="url(#win)"><use href="#scene" xlink:href="#scene" filter="url(#backdrop)"/>'
             f'<rect x="{WX}" y="{WY}" width="{ww}" height="{wh}" fill="url(#tint)"/>'
             f'<rect x="{WX}" y="{WY}" width="{ww}" height="{wh}" fill="url(#sheen)"/>'
             f'<ellipse cx="{WX + ww * 0.3}" cy="{WY}" rx="{ww * 0.45}" ry="40" fill="#fff" opacity="0.10" filter="url(#soft)"/></g>')
parts.append(f'<rect x="{WX + 0.75}" y="{WY + 0.75}" width="{ww - 1.5}" height="{wh - 1.5}" rx="{RAD * S - 0.75}" fill="none" stroke="url(#window-rim)" stroke-width="1.5"/>')
parts.append(f'<rect x="{WX + 2.5}" y="{WY + 2.5}" width="{ww - 5}" height="{wh - 5}" rx="{RAD * S - 2.5}" fill="none" stroke="#fff" stroke-opacity="0.07" stroke-width="1"/>')
parts.append(f'<g transform="translate({WX} {WY}) scale({S})">')
swell = Path("assets/swell.svg").read_text().split(">", 1)[1].split("</svg>")[0]
parts.append(f'<g clip-path="url(#win)" transform="translate({-WX} {-WY})"><g transform="translate({WX} {WY+WH-193}) scale(.875 .839)" opacity=".68">{swell}</g></g>')
parts += window_content()
parts.append("</g>")
parts.append("</g></svg>")
open("assets/banner.svg", "w").write("\n".join(parts) + "\n")
