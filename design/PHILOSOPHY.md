# Design philosophy

Owner rules come first. Where this file and `AGENTS.md` differ, `AGENTS.md` wins.

1. Professional first: dense, legible, keyboard first. No icons, no emojis (see `apple-design`).
2. One source of truth: `design/tokens.json`. Never hard-code a color or radius that a token covers.
3. Golden ratio colors: hue step 137.5 degrees, usage shares fall by 0.618 per color. Always ask the owner for 4, 6 or 8 colors first; 6 if they have no preference.
4. Concentric corners: inner radius = outer radius minus the padding between them, never below half the outer radius.
5. Contrast: ink on surface at least 4.5:1 (checked by `palette.py check`).
6. Every design decision gets one line in `design/DECISIONS.md` with date and reason.

Regenerate with `python design/palette.py generate --colors 6`; verify with `python design/palette.py check`.
