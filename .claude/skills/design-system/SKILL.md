---
name: design-system
description: Colors, corner radii and the design card. Use when choosing or
  changing a palette, color, corner radius or design token, when starting UI
  work in a repo without `design/`, or when handing design over.
---
# Design system

Read `design/PHILOSOPHY.md` and `design/HANDOFF.md` first (if `HANDOFF.md`, `DECISIONS.md` or `tokens.json` are missing, create them after the first `generate`). Values live in
`design/tokens.json`; do not hard-code what a token covers.

## Palette
1. Ask the owner how many colors: 4, 6 or 8 (clickable choice; 6 is the
   default if they have no preference). Ask for a base hue if they have a brand.
2. Run `python design/palette.py generate --colors N [--hue H] [--radius R]`.
   It writes `tokens.json`, `palette.md` and `palette.png` (needs Pillow for the PNG).
3. Golden ratio: hue step 137.5 degrees, use shares fall by 0.618.
4. Save `palette.png` and `palette.md` to the project files too.
5. Add one line to `design/DECISIONS.md`.

## Radius
Concentric: inner = outer minus padding, never below half the outer
radius (a 16 px card never has a nested radius under 8 px).

## Verify
`python design/palette.py check` must pass (CI runs it). Update
`design/HANDOFF.md` when stopping, so a human studio or another agent can continue.
