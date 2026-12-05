Make the faves at the top of the VERBS page compact. File: lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart (the faves block above the A–Z list; used by the phone remote and Big Picture). Reference: design/mobile/screens/Remote faves.html, option A (open it in a browser and match it).

LOOK ONLY. Keep which verbs are faves and their order, tap to select, long-press to pin, and how faves are edited.

1. REPLACE THE 2×5 BOX GRID WITH COMPACT PILLS
- Replace the two rows of fixed-width boxes (which cut names off, e.g. "Goes to the …") with a Wrap: spacing 4, runSpacing 4, crossAxisAlignment center.
- First item: a small teal star (filled star, 12 px, #7FB4CF, in a 16 px wide slot). It marks the block as faves. There is no separate "FAVES" label row.
- Each fave is a pill:
  - Height 24, horizontal padding 8, radius 12, fill #242B32.
  - Label 12 px w600 #DDE3E8, one line. The pill is exactly as wide as its label: NEVER truncate or ellipsize.
- Selected fave: fill accentSoft #20313C, inset 1 px accentBright #5A8EAB, label #CFE7F3.
- Pinned fave: inset 1 px #3A6076, plus the 14 px teal pin badge (#5A8EAB circle, #0C1A22 filled pin 8.5 px) on the top-right, offset −5, −4, with a 2 px ring in the background colour. Use clipBehavior: Clip.none so the badge isn't cut off.

2. THE BLOCK
- Padding fromLTRB(7, 7, 7, 8). Background rgba(90,142,171,.04), 1 px bottom border rgba(255,255,255,.07), then the A–Z list.
- Ten average faves should take about three rows (~80 px), roughly the height of today's two rows of boxes.
- If there are more faves than fit in 3 rows, shrink the pill font to 11 px before adding a 4th row.

CHECK
- On a 390 pt iPhone, all ten faves show their full names ("Goes to the Net", "Celebrates a Goal"), with no "…".
- The block is no taller than today's two rows of boxes.
- Selected and pinned show teal, and the pin badge isn't clipped.
- Tap, long-press pin and editing faves work as before.
- flutter analyze passes with no new warnings.
