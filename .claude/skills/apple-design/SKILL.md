---
name: apple-design
description: Design and review user interfaces in Apple's Human Interface
  Guidelines style, tuned for professional tools. Use when building,
  reviewing or improving a screen, dashboard, form or app UI, or when the
  owner says "Apple style", "HIG" or "Liquid Glass".
license: MIT
---
# Apple design (pro)

Adapted from apple-design-skill by Peilin Wu (MIT),
https://github.com/dickwu/apple-design-skill. This is a condensed,
owner-tuned version. Apple's guideline text is not copied here; for
detail open the page at https://developer.apple.com/design/human-interface-guidelines/
and cite it by name. AGENTS.md wins on conflict.

## Owner rules (override the upstream skill)
- Professional first. Design for people who use the tool for hours:
  dense but legible, keyboard first, fast, predictable. Not consumer
  onboarding, marketing gloss or playful motion.
- No icons and no emojis anywhere: not in UI, copy, mockups, reports or
  commit messages. Use text labels. Where an app icon or symbol is
  unavoidable, say so and ask; do not add one.
- Do not recommend SF Symbols, icon sets or decorative illustration.

## Principles (check in this order)
Purpose, agency, responsibility, familiarity, flexibility, simplicity,
craft. A screen that breaks one has a bigger problem than any detail.

## Review: five lenses, in order
1. Accessibility (failures are Critical): text scales; body 17 pt mobile
   or 13 pt desktop, never below 11 or 10 pt; contrast 4.5:1 for normal
   text, 3:1 for large or bold, computed from real values; targets 44 pt
   mobile or 28 pt desktop minimum comfortable; nothing by color alone;
   full keyboard use; reduced motion and transparency respected.
2. Platform conventions: system navigation (tab bar or sidebar, toolbar,
   menu bar on desktop with every command reachable, standard shortcuts);
   sheets with a clear way out; settings in the standard place;
   light and dark with semantic colors.
3. Visual craft: one color means one thing; few type sizes, hierarchy by
   size and weight; alignment and grouping show structure; blur and glass
   only on floating functional layers, never on content; one restrained
   signature element at most.
4. Interaction: immediate feedback, determinate progress, undo over
   confirm, destructive actions warned with Cancel, alerts rare.
5. Writing: labels say what happens ("Save changes", not "Submit");
   errors say what failed and how to fix it; consistent capitalization;
   no filler.

## Pro defaults when building
- Information density: tables, lists, inspectors and split views over
  cards and hero sections. Compact control sizes are fine on desktop.
- Command surface: search, shortcuts, bulk actions, saved views.
- Calm color: neutral surfaces, one accent for primary action and
  status. Tabular numerals for data.
- Web output: system font stack, CSS variables for color and spacing,
  `prefers-color-scheme`, `prefers-reduced-motion`, visible focus.

## Report format
Summary (rating: Excellent, Good, Needs work, Critical issues), then
Critical, Improvements (tagged High, Medium, Low), What works. Each
finding: what, why (principle or HIG page by name), fix with exact
values. Say what could not be verified. Do not review from memory when
a page can be read.
