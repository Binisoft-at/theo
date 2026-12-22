"""Prototype of the Theo buddy as SVG, in a 1000 x 1000 master space.
The SwiftUI port (TheoBuddy.swift) uses the same numbers divided by 1000."""
import sys

# Body (the notebook's front cover)
L, T, R, B = 250, 175, 700, 675     # 450 x 500 -> width/height 0.90
RAD = 96                            # strongly rounded corners
F = 128                             # folded corner size (top right)

BODY = "#5F8FEB"; LIGHT = "#A2BFFA"; SHADE = "#3564B7"; FACE = "#17213B"
IVORY = "#F6EBDA"; IVORY_SHADE = "#DCC6A6"
MINT = "#79E2C3"; MINT_LIGHT = "#B4F3E0"; MINT_SHADE = "#3DB892"


def body_path(dx=0, dy=0):
    l, t, r, b = L + dx, T + dy, R + dx, B + dy
    k = 16  # small rounding at the fold's two corners
    return (f"M {l+RAD} {t} H {r-F-k} Q {r-F} {t} {r-F+k*0.7} {t+k*0.7} "
            f"L {r-k*0.7} {t+F-k*0.7} Q {r} {t+F} {r} {t+F+k} "
            f"V {b-RAD} A {RAD} {RAD} 0 0 1 {r-RAD} {b} H {l+RAD} "
            f"A {RAD} {RAD} 0 0 1 {l} {b-RAD} V {t+RAD} A {RAD} {RAD} 0 0 1 {l+RAD} {t} Z")


def flap_path():
    # The corner folded over: (R-F, T) -> (R, T+F) -> (R-F, T+F), corners rounded.
    a = (R - F, T); b = (R, T + F); c = (R - F + 6, T + F - 6)
    k = 18
    return (f"M {a[0]} {a[1]+k} Q {a[0]} {a[1]} {a[0]+k*0.7} {a[1]+k*0.7} "
            f"L {b[0]-k*0.7} {b[1]-k*0.7} Q {b[0]} {b[1]} {b[0]-k} {b[1]} "
            f"L {c[0]+26} {c[1]} Q {c[0]} {c[1]} {c[0]} {c[1]-26} Z")


def eyes(expr):
    cx, ey = 486, 322
    gap = 54
    out = []
    for x in (cx - gap, cx + gap):
        if expr in ("neutral", "uncertain", "listening"):
            out.append(f'<rect x="{x-14}" y="{ey-26}" width="28" height="52" rx="14" fill="{FACE}"/>')
        elif expr == "happy":   # soft upward bows
            out.append(f'<path d="M {x-17} {ey+6} Q {x} {ey-20} {x+17} {ey+6}" stroke="{FACE}" stroke-width="10" fill="none" stroke-linecap="round"/>')
        elif expr == "resting":  # closed, downward bows
            out.append(f'<path d="M {x-17} {ey-2} Q {x} {ey+18} {x+17} {ey-2}" stroke="{FACE}" stroke-width="10" fill="none" stroke-linecap="round"/>')
    return "".join(out)


def mouth(expr):
    cx, my = 486, 390
    if expr == "happy":
        return f'<path d="M {cx-38} {my-6} Q {cx} {my+34} {cx+38} {my-6}" stroke="{FACE}" stroke-width="10" fill="none" stroke-linecap="round"/>'
    if expr == "uncertain":
        return f'<path d="M {cx-20} {my+6} Q {cx} {my+8} {cx+20} {my+4}" stroke="{FACE}" stroke-width="10" fill="none" stroke-linecap="round"/>'
    return f'<path d="M {cx-34} {my} Q {cx} {my+28} {cx+34} {my}" stroke="{FACE}" stroke-width="11" fill="none" stroke-linecap="round"/>'


def svg(expr="neutral", bg=None, size=512, detail="full", lift=0):
    rings = ""
    for cy in (318, 436, 554):
        rings += (f'<ellipse cx="{L+50}" cy="{cy+4}" rx="15" ry="18" fill="{SHADE}" opacity="0.65"/>'
                  f'<rect x="{L-78}" y="{cy-31}" width="136" height="62" rx="31" fill="url(#ivory)" filter="url(#soft)"/>')
    check = (f'<g transform="translate(0,{-lift})">'
             f'<path d="M 338 540 L 446 642 L 688 408" stroke="{MINT_SHADE}" stroke-width="92" fill="none" stroke-linecap="round" stroke-linejoin="round" transform="translate(0,12)"/>'
             f'<path d="M 338 540 L 446 642 L 688 408" stroke="url(#mint)" stroke-width="92" fill="none" stroke-linecap="round" stroke-linejoin="round"/>'
             f'<path d="M 336 522 L 444 622 L 676 400" stroke="{MINT_LIGHT}" stroke-width="18" fill="none" stroke-linecap="round" stroke-linejoin="round" opacity="0.75" transform="translate(0,-6)"/>'
             f'</g>')
    hands = (f'<g transform="translate(0,{-lift})">'
             f'<ellipse cx="318" cy="590" rx="62" ry="54" transform="rotate(-20 318 590)" fill="url(#hand)" filter="url(#soft)"/>'
             f'<ellipse cx="688" cy="496" rx="62" ry="54" transform="rotate(28 688 496)" fill="url(#hand)" filter="url(#soft)"/>'
             f'</g>')
    feet = (f'<ellipse cx="378" cy="694" rx="72" ry="46" fill="url(#foot)" filter="url(#soft)"/>'
            f'<ellipse cx="586" cy="694" rx="72" ry="46" fill="url(#foot)" filter="url(#soft)"/>')
    shadow = f'<ellipse cx="482" cy="738" rx="250" ry="24" fill="#000" opacity="0.16" filter="url(#blur)"/>'
    back = f'<path d="{body_path(20, 12)}" fill="{SHADE}"/>'
    page_edge = f'<path d="{body_path(10, 6)}" fill="{IVORY_SHADE}"/>'
    body = f'<path d="{body_path()}" fill="url(#body)" filter="url(#clay)"/>'
    sheen = f'<ellipse cx="400" cy="250" rx="130" ry="60" fill="#fff" opacity="0.10" filter="url(#blur)"/>'
    flap = (f'<path d="{flap_path()}" fill="#000" opacity="0.18" filter="url(#blur)" transform="translate(-6,8)"/>'
            f'<path d="{flap_path()}" fill="url(#ivory)" filter="url(#soft)"/>')
    face = eyes(expr) + mouth(expr)
    parts = [shadow, feet, back, page_edge, body, sheen, flap, rings, face]
    if detail == "full":
        parts += [check, hands]
    elif detail == "avatar":
        parts += [check]
    background = f'<rect width="1000" height="1000" fill="{bg}"/>' if bg else ""
    if bg == "tile":
        background = '<rect width="1000" height="1000" fill="url(#tile)"/>'
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 1000" width="{size}" height="{size}">
<defs>
 <radialGradient id="body" cx="0.28" cy="0.18" r="1.05">
  <stop offset="0" stop-color="#86A9F4"/><stop offset="0.3" stop-color="{BODY}"/><stop offset="0.72" stop-color="#4A78DA"/><stop offset="1" stop-color="{SHADE}"/>
 </radialGradient>
 <radialGradient id="hand" cx="0.35" cy="0.3" r="0.8"><stop offset="0" stop-color="{LIGHT}"/><stop offset="0.45" stop-color="{BODY}"/><stop offset="1" stop-color="{SHADE}"/></radialGradient>
 <linearGradient id="foot" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#4A78DA"/><stop offset="1" stop-color="{SHADE}"/></linearGradient>
 <linearGradient id="ivory" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFF8EE"/><stop offset="1" stop-color="{IVORY_SHADE}"/></linearGradient>
 <linearGradient id="mint" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{MINT_LIGHT}"/><stop offset="0.55" stop-color="{MINT}"/><stop offset="1" stop-color="{MINT_SHADE}"/></linearGradient>
 <linearGradient id="tile" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#3D74E4"/><stop offset="1" stop-color="#1D4AB0"/></linearGradient>
 <filter id="blur" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="10"/></filter>
 <filter id="soft" x="-20%" y="-20%" width="140%" height="140%">
  <feGaussianBlur in="SourceAlpha" stdDeviation="5" result="b"/><feOffset dx="-4" dy="-6" result="o"/>
  <feComposite in="SourceAlpha" in2="o" operator="out" result="inner"/>
  <feFlood flood-color="#000" flood-opacity="0.22"/><feComposite in2="inner" operator="in" result="shadow"/>
  <feMerge><feMergeNode in="SourceGraphic"/><feMergeNode in="shadow"/></feMerge>
 </filter>
 <filter id="clay" x="-10%" y="-10%" width="120%" height="120%">
  <feGaussianBlur in="SourceAlpha" stdDeviation="14" result="b"/><feOffset dx="-14" dy="-18" result="o"/>
  <feComposite in="SourceAlpha" in2="o" operator="out" result="inner"/>
  <feFlood flood-color="{SHADE}" flood-opacity="0.75"/><feComposite in2="inner" operator="in" result="shadow"/>
  <feOffset in="b" dx="12" dy="14" result="o2"/>
  <feComposite in="SourceAlpha" in2="o2" operator="out" result="inner2"/>
  <feFlood flood-color="#fff" flood-opacity="0.18"/><feComposite in2="inner2" operator="in" result="light"/>
  <feMerge><feMergeNode in="SourceGraphic"/><feMergeNode in="shadow"/><feMergeNode in="light"/></feMerge>
 </filter>
</defs>
{background}
{"".join(parts)}
</svg>'''


if __name__ == "__main__":
    out = sys.argv[1]
    cells = [("neutral", "#F8F7F4", "full"), ("happy", "#F8F7F4", "full"), ("resting", "#111727", "full"),
             ("neutral", "#111727", "avatar"), ("uncertain", "#FFFFFF", "mark"), ("neutral", "tile", "full")]
    html = "<html><body style='margin:0;background:#ddd;display:flex;flex-wrap:wrap;gap:8px;padding:8px'>"
    for e, bg, d in cells:
        html += f"<div>{svg(e, bg, 300, d)}</div>"
    html += "<div style='display:flex;gap:6px;align-items:end'>" + "".join(svg('neutral', '#F8F7F4', s, 'avatar' if s < 64 else 'full') for s in (24, 32, 48, 64, 96)) + "</div>"
    html += "</body></html>"
    open(out, "w").write(html)
