"""Draws assets/banner.svg, the README banner: the Tide window as Liquid Glass over the icon's waves.

Run from the repository root after changing the icon or the app's look:

    python3 scripts/banner.py

The window mirrors the app's dark theme (colours from `Theme` and `accent` in src/ui.rs).
"""
import base64, os, subprocess, sys, tempfile

W, H = 1280, 720
FONT = "-apple-system, BlinkMacSystemFont, 'SF Pro Display', 'SF Pro Text', 'Segoe UI', Roboto, Helvetica, Arial, sans-serif"
with tempfile.TemporaryDirectory() as tmp:
    small = os.path.join(tmp, "icon.png")
    subprocess.run(["sips", "-Z", "264", "assets/icon.png", "--out", small], check=True, capture_output=True)
    icon = base64.b64encode(open(small, "rb").read()).decode()

# Window, in the app's own logical pixels, drawn scaled up.
S = 1.2
WX, WY, WW, WH = 572, 124, 540, 376  # logical size; on-canvas origin
RAD = 26

DL = ("#2986ff", "#1fdcf9")
SD = ("#2dbe7a", "#26d9c1")
PA = ("#8c8c8c", "#b3b3b3")

rows = [
    ("Tears of Steel", "63%", DL, 0.63, "345 MB of 545 MB  ·  ↓ 8.4 MB/s  ·  18 peers  ·  24s left", "pause", True),
    ("Cosmos Laundromat", "28%", DL, 0.28, "61 MB of 220 MB  ·  ↓ 3.1 MB/s  ·  9 peers  ·  51s left", "pause", False),
    ("Sintel", "Seeding", SD, 1.0, "123 MB  ·  ↑ 640 KB/s  ·  4 peers", "pause", False),
    ("Big Buck Bunny", "Paused", PA, 1.0, "264 MB", "play", False),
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
        return f'<path d="M{x - 4} {y + 4} L{x + 4} {y - 4} M{x - 1.5} {y - 4} L{x + 4} {y - 4} L{x + 4} {y + 1.5}" {c}/>'
    if kind == "remove":
        return f'<path d="M{x - 4} {y - 4} L{x + 4} {y + 4} M{x + 4} {y - 4} L{x - 4} {y + 4}" {c}/>'


def window_content():
    o = []
    # traffic lights
    for i, col in enumerate(["#ff5f57", "#febc2e", "#28c840"]):
        o.append(f'<circle cx="{20 + i * 20}" cy="28" r="6" fill="{col}"/>')
    o.append(f'<text x="96" y="33" font-size="15" font-weight="700" fill="#fff" fill-opacity="0.94">Tide</text>')
    o.append(f'<text x="140" y="32.5" font-size="11.5" fill="#fff" fill-opacity="0.56">↓ 11.5 MB/s   ↑ 640 KB/s</text>')
    # pills
    px_ = WW - 16
    for label, kbd, w in [("Open", "⌘O", 74), ("Paste magnet", "⌘V", 130)]:
        x0 = px_ - w
        o.append(f'<rect x="{x0}" y="15" width="{w}" height="26" rx="13" fill="#fff" fill-opacity="0.08" stroke="#fff" stroke-opacity="0.13"/>')
        o.append(f'<text x="{x0 + 12}" y="32" font-size="11.5" font-weight="600" fill="#fff" fill-opacity="0.94">{label}'
                 f'<tspan fill-opacity="0.45" dx="5">{kbd}</tspan></text>')
        px_ = x0 - 8
    # rows
    y = 56
    rh, gap, inset = 70, 8, 12
    for n, (name, status, (c1, c2), prog, meta, toggle, hover) in enumerate(rows):
        x0, w = inset, WW - 2 * inset
        o.append(f'<rect x="{x0}" y="{y}" width="{w}" height="{rh}" rx="18" fill="url(#card)" stroke="#fff" stroke-opacity="{0.22 if hover else 0.13}"/>')
        bx = x0 + 16
        bw = w - 16 - 100
        o.append(f'<text x="{bx}" y="{y + 24}" font-size="13" font-weight="600" fill="#fff" fill-opacity="0.94">{name}</text>')
        scol = {"Paused": "#ffffff", "Seeding": "#5ff0b4"}.get(status, "#8eeeff")
        sop = 1 if status != "Paused" else 0.56
        o.append(f'<text x="{bx + bw}" y="{y + 23}" font-size="11" font-weight="600" text-anchor="end" fill="{scol}" fill-opacity="{sop}">{status}</text>')
        o.append(f'<rect x="{bx}" y="{y + 33}" width="{bw}" height="6" rx="3" fill="#fff" fill-opacity="0.10"/>')
        gid = f"bar{n}"
        o.append(f'<linearGradient id="{gid}" x1="0" x2="1"><stop offset="0" stop-color="{c1}"/><stop offset="1" stop-color="{c2}"/></linearGradient>')
        o.append(f'<rect x="{bx}" y="{y + 33}" width="{bw * prog:.1f}" height="6" rx="3" fill="url(#{gid})"/>')
        if status not in ("Paused", "Seeding"):
            o.append(f'<rect x="{bx}" y="{y + 33}" width="{bw * prog:.1f}" height="6" rx="3" fill="{c2}" filter="url(#glow)" opacity="0.7"/>')
        o.append(f'<text x="{bx}" y="{y + 56}" font-size="10.5" fill="#fff" fill-opacity="0.56">{meta}</text>')
        # buttons
        cx0 = x0 + w - 74
        op = 0.9 if hover else 0.38
        for j, kind in enumerate([toggle, "reveal", "remove"]):
            cx = cx0 + j * 26
            cy = y + rh / 2
            if hover and j == 0:
                o.append(f'<circle cx="{cx}" cy="{cy}" r="12" fill="#fff" fill-opacity="0.16"/>')
            o.append(button(kind, cx, cy, op))
        y += rh + gap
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
parts.append('<filter id="glow" x="-10%" y="-300%" width="120%" height="700%"><feGaussianBlur stdDeviation="3"/></filter>')
parts.append('<filter id="soft" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="14"/></filter>')
parts.append('<linearGradient id="card" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.12"/><stop offset="1" stop-color="#fff" stop-opacity="0.04"/></linearGradient>')
parts.append(f'<linearGradient id="tint" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#0a1838" stop-opacity="0.30"/><stop offset="1" stop-color="#050c22" stop-opacity="0.52"/></linearGradient>')
parts.append(f'<linearGradient id="rim" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.75"/><stop offset="0.35" stop-color="#fff" stop-opacity="0.10"/><stop offset="0.7" stop-color="#fff" stop-opacity="0.06"/><stop offset="1" stop-color="#fff" stop-opacity="0.45"/></linearGradient>')
parts.append(f'<linearGradient id="sheen" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.16"/><stop offset="0.18" stop-color="#fff" stop-opacity="0.03"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>')
parts.append('<linearGradient id="pill" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.30"/><stop offset="1" stop-color="#fff" stop-opacity="0.12"/></linearGradient>')
parts.append("</defs>")

parts.append('<g clip-path="url(#frame)">')
# scene
parts.append('<g id="scene">')
parts.append(f'<rect width="{W}" height="{H}" fill="url(#sky)"/>')
parts.append('<circle cx="1120" cy="90" r="360" fill="url(#blob1)"/>')
parts.append('<circle cx="760" cy="300" r="300" fill="url(#blob2)"/>')
parts.append('<circle cx="180" cy="120" r="280" fill="url(#blob3)"/>')
parts += waves()
parts.append("</g>")

# left: icon, name, tagline, pills
parts.append(f'<image x="92" y="150" width="132" height="132" href="data:image/png;base64,{icon}" xlink:href="data:image/png;base64,{icon}"/>')
parts.append('<text x="96" y="380" font-size="92" font-weight="800" letter-spacing="-2" fill="#fff">Tide</text>')
parts.append('<text x="98" y="432" font-size="29" font-weight="500" fill="#fff" fill-opacity="0.92">A small, fast torrent client</text>')
parts.append('<text x="98" y="470" font-size="29" font-weight="500" fill="#fff" fill-opacity="0.92">for macOS.</text>')
x = 98
for label in ["Native", "8 MB", "Liquid Glass"]:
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
parts.append(f'<rect x="{WX + 0.75}" y="{WY + 0.75}" width="{ww - 1.5}" height="{wh - 1.5}" rx="{RAD * S - 0.75}" fill="none" stroke="url(#rim)" stroke-width="1.5"/>')
parts.append(f'<rect x="{WX + 2.5}" y="{WY + 2.5}" width="{ww - 5}" height="{wh - 5}" rx="{RAD * S - 2.5}" fill="none" stroke="#fff" stroke-opacity="0.07" stroke-width="1"/>')
parts.append(f'<g transform="translate({WX} {WY}) scale({S})">')
parts += window_content()
parts.append("</g>")
parts.append("</g></svg>")
open("assets/banner.svg", "w").write("\n".join(parts) + "\n")
