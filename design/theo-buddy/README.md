# Theo, the task buddy

The drawing of Theo's buddy (Unison Buddy Design System 1.0): a blue notebook with three ivory
rings on the left, a folded corner at the top right, a small dark face and a mint check.

- `Shared/Design/TheoBuddy.swift` draws it in the apps, on the watch and in the widgets.
- `buddy.py` is the same drawing as SVG (the 1000 × 1000 master; the Swift file uses the same
  numbers). `icon.py` turns it into the app icons; `render.js` renders an HTML file to PNG with
  the Playwright Chromium:

```bash
python3 icon.py light icon-light.html && node render.js $PWD/icon-light.html icon-light.png 1024 1024
```

Kinds: `light`, `dark`, `tinted` (iOS), `watch`, `mac` (the Mac's sizes are scaled from 1024).
Change the drawing in both places, so the icon and the app's figure stay the same character.
