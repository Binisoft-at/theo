# Theo, the task buddy

The drawing of Theo's buddy (Unison Buddy Design System 1.0): a blue notebook with three ivory
rings on the left, a folded corner at the top right, a small dark face and a mint check.

- `Shared/Design/TheoBuddy.swift` draws it in the apps, on the watch and in the widgets.
- `buddy.py` is the same drawing as SVG (the 1000 × 1000 master; the Swift file uses the same
  numbers). `render.js` renders an HTML file to PNG with the Playwright Chromium.
- The app icons are not drawn from this: they are the delivered artwork "Unison App Icons
  Original Look v1.0" (Theo, 1024 × 1024, opaque). iPhone, iPad and the watch use it as is; the
  Mac sizes put the same picture into the Mac's rounded tile (824 of 1024, corner radius 185, a
  soft shadow). There are no designed dark or tinted variants, so iOS makes its own.

Change the drawing in both places, so the figure stays the same character.
