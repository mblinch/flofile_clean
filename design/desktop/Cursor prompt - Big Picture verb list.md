Polish the VERBS page word list (List view) in lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart (_verbListView and its helpers, plus the Faves / recent row above it). Used by Big Picture and the phone remote. Reference: design/desktop/Big Picture verb list.html, (open it in a browser and match it).

LOOK ONLY. Keep:
- sorting and grouping by letter
- tap to select, long-press to pin
- Faves behaviour, the recent list and its taps
- Custom verb behaviour
- List/Wheel switching
- fitting/scrolling rules

1. ROWS: DARKER BACKGROUND, ALTERNATING SHADING, NO DIVIDER LINES
- The VERBS page area under the tab bar (Faves/Recent, the list and Custom) sits on a darker background, #0F1316. The tab bar stays as it is.
- Remove the hairline dividers between letter rows.
- Every other letter row (2nd, 4th, …) gets a background of white at 4% over the darker background. The others are transparent.
- Each row:
  - Full width, min height 38, padding fromLTRB(0, 5, 8, 5).
  - The list as a whole is clipped to radius 10.
- Wrapped rows (long P or S lines) keep one background for the whole row.

2. LETTER COLUMN
- Keep the letters exactly as they are now: white, current size and weight, with the existing white glow (the same glow as the jersey numbers).
- Put them in a fixed 34 px column, centred, so every row's words line up.
- Aligned to the first line of words.

3. WORDS
- 14.5 px w500 #DDE3E8, padding 4×8, radius 7. A soft press/hover highlight: white at 5%.
- Separators "·": 12 px w700 #3E464D.
  - Attach each separator to the END of the word before it (word + dot as one no-wrap unit), so a wrapped line never starts with a dot. No dot after the last word in a row.
- Selected verb: fill accentSoft #20313C, inset 1 px accentBright border, text #CFE7F3.
- Pinned verb: inset 1 px #3A6076 border, plus the 15 px teal pin badge (#5A8EAB circle, dark #0C1A22 filled push-pin 9 px) on the top-right corner, offset −5, −5, with a 2 px ring in the background colour (#0F1316). It mustn't be clipped. Same as the player tiles.
- No orange or gold anywhere.

4. FAVES + RECENT ROW
- One row, 8 px gap, 30 px tall.
- Faves: chip fill #242B32, radius 9, star icon 14 px #959AA0, label 13 px w600 #C9D0D6. Active Faves: the teal selected style.
- Recent: a flexible bar, radius 9, fill rgba(90,142,171,.08), 1 px border rgba(90,142,171,.18).
  - Clock-counter-clockwise icon 14 px in accentBright, then the recent verbs as 13 px w500 #D4DCE2 words with "·" #3E464D between them.
  - One line, clipped at the right edge with a short fade (no wrap).

5. CUSTOM
- Under the list, 10 px gap: a "CUSTOM" label (10.5 px w700, letter-spacing .14em, #6A6E73) followed by a dashed button "+ Custom verb":
  - 1 px dashed rgba(90,142,171,.45), radius 7, accentBright 14.5 px w600, plus icon.
  - Replaces the separate empty Custom box. Same tap/long-press as the old Custom slot.
- Existing custom verbs, if any, show as words in that row before the button, using the word style from section 3.

CHECK
- The list sits on the darker #0F1316 background. Rows alternate a faint shade with no divider lines. Long rows wrap without starting a line with "·".
- Letters are still white with their glow, and line up in one column.
- Selected and pinned verbs are teal, and the pin badge isn't clipped.
- Faves and Recent sit on one row, and Recent never wraps.
- "+ Custom verb" works like before.
- Same behaviour everywhere. flutter analyze passes with no new warnings.
