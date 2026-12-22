import sys, re
sys.path.insert(0, '.')
import buddy

def figure_group(scale, cx, cy):
    s = buddy.svg('neutral', None, 1024, 'full')
    defs = s[s.index('<defs>'):s.index('</defs>') + 7]
    body = s[s.index('</defs>') + 7:s.rindex('</svg>')]
    g = f'<g transform="translate({cx},{cy}) scale({scale}) translate(-461,-468)">{body}</g>'
    return defs, g

def icon(kind, out):
    if kind == 'watch':
        defs, g = figure_group(1.12, 505, 520)
    elif kind == 'mac':
        defs, g = figure_group(1.02, 505, 512)
    else:
        defs, g = figure_group(1.20, 503, 522)
    extra = '''
 <linearGradient id="bgLight" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#3B6FE2"/><stop offset="1" stop-color="#1A41A0"/></linearGradient>
 <linearGradient id="bgDark" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#1F2A44"/><stop offset="1" stop-color="#0B1020"/></linearGradient>
 <radialGradient id="glow" cx="0.3" cy="0.22" r="0.7"><stop offset="0" stop-color="#ffffff" stop-opacity="0.22"/><stop offset="1" stop-color="#ffffff" stop-opacity="0"/></radialGradient>
 <filter id="drop" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur in="SourceAlpha" stdDeviation="18"/><feOffset dy="14"/><feComponentTransfer><feFuncA type="linear" slope="0.35"/></feComponentTransfer><feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge></filter>
 <filter id="figshadow" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur in="SourceAlpha" stdDeviation="16"/><feOffset dy="10"/><feComponentTransfer><feFuncA type="linear" slope="0.28"/></feComponentTransfer><feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge></filter>
'''
    defs = defs.replace('<defs>', '<defs>' + extra)
    bg = 'url(#bgDark)' if kind == 'dark' else 'url(#bgLight)'
    if kind == 'tinted':
        bg = '#000'
    if kind == 'mac':
        tile = (f'<g filter="url(#drop)"><rect x="100" y="100" width="824" height="824" rx="185" fill="{bg}"/>'
                f'<rect x="100" y="100" width="824" height="824" rx="185" fill="url(#glow)"/></g>')
        clip = '<clipPath id="tileclip"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath>'
        defs = defs.replace('</defs>', clip + '</defs>')
        content = tile + f'<g clip-path="url(#tileclip)"><g filter="url(#figshadow)">{g}</g></g>'
    else:
        glow = '' if kind == 'tinted' else '<rect width="1024" height="1024" fill="url(#glow)"/>'
        content = f'<rect width="1024" height="1024" fill="{bg}"/>{glow}<g filter="url(#figshadow)">{g}</g>'
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">{defs}{content}</svg>'
    style = 'filter:grayscale(1) brightness(1.55) contrast(1.05);' if kind == 'tinted' else ''
    open(out, 'w').write(f"<html><body style='margin:0;background:transparent'><div style='{style}width:1024px;height:1024px'>{svg}</div></body></html>")

if __name__ == '__main__':
    icon(sys.argv[1], sys.argv[2])
