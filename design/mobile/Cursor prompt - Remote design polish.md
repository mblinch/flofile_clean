Visual polish for the phone remote (lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart). Reference: design/mobile/screens/Remote polish.html. Open it in a browser and match it.

LOOK ONLY. Don't change any behaviour, commands, swipe paging, long-press pinning, the List/Wheel toggle, roster or verb ordering, or what any button does. Keep _VerbColumnGrid's fit-to-height sizing (no scrolling); only the styling inside it changes.

1. SPACING
- Use one 14 px side margin for every block: header, caption box, Period row, page switcher, grids, ALSO row, tools bar and dock.
- The roster and verb grids should line up exactly with the caption box edges. Right now the tiles sit a few px wider.
- Grid gaps: 5–6 px.

2. PAGE SWITCHER (_mainSwitch / _mainSwitchHalf, _mainDots)
- Make TOR · VERBS · FLA one segmented control styled like the Period row:
  - Track: panel colour #181D22 with a 1 px rgba(255,255,255,.06) border, radius 11, padding 3.
  - Selected segment: accentSoft #20313C fill, inset 1 px accentEdge #3A6076 border, text #E8EEF4.
  - Others: text #959AA0.
  - Height 34, labels 13 px w700, letter-spacing .06em.
- Remove _mainDots(). Swiping between pages still works and still updates the selected segment.
- Keep the existing indicators on the VERBS label, recoloured teal: a 6 px #5A8EAB dot when a verb is chosen and a 12 px #7FB4CF pin when one is pinned, with 5 px spacing.
- Period selected segment: use the same selected style so the two controls match.

3. SELECTED + PINNED: TEAL ONLY, NO ORANGE (verbs and players)
- Remove orange/warm (MobileDesign.warm, #E8763A and its tints) from the remote completely: verb labels, player tiles, the VERBS tab indicator, and the caption verb highlight.
- Selected (whatever currently shows warm/orange, e.g. selectedKey and the selected player):
  - Fill accentSoft #20313C and a 1 px border in accentBright #5A8EAB.
  - Label #CFE7F3. On player tiles, the number #CFE7F3 and the name #9FC7DB.
  - Replace today's blue border + orange text combo.
- Pinned (pinnedKey / pinnedPlayerCode / customPinned):
  - 1 px border accentEdge #3A6076.
  - A 16 px teal circle badge (#5A8EAB) with a dark (#0C1A22) 9.5 px filled push-pin icon, sitting on the tile's top-right corner (offset −5, −4) with a 2 px ring in the screen background colour.
  - Remove the inline gold pin icon that currently squeezes the label.
  - Selected + pinned shows both: the teal fill + bright border, and the badge.
- The badge must not be clipped. Use a Stack with clipBehavior: Clip.none, and don't clip the tile.
- If the caption preview highlights the verb phrase, use #8EC3DD instead of orange.

4. VERB LIST (_VerbColumnGrid)
- Tiles:
  - Panel #181D22, radius 10, no border unless selected/pinned.
  - Label w600, colour #DDE3E8, horizontal padding 10.
- One line only. Use FittedBox(fit: BoxFit.scaleDown), or measure with TextPainter and shrink, down to a 10.5 px floor. "Celebrates a Goal" and "Player Introductions" must stay on one line.
- A–Z index: drop the separate letter gutter column. Draw the letter inside the first tile of each letter group:
  - Top-left, 6 px in from the left, 3 px down.
  - 8.5 px w800, accentBright #5A8EAB at 80% opacity.
  - This gives the tiles the full column width.
- Custom: a full-width row under the three columns (still counted in the fit-to-height maths).
  - Height = row height, radius 10.
  - 1 px dashed border rgba(90,142,171,.45), label "+ Custom verb" in accentBright 13 px w600.
  - Keep its tap, long-press and active/pinned states using the styles above.
- ACTIONS heading: keep it and the List/Wheel toggle. The toggle's selected style matches section 2.

5. ROSTER (_playerGrid)
- Tiles:
  - Panel #181D22, radius 11, height 54 (or the current fitted height if it's computed; just don't go taller than 62).
  - Name: uppercase 9 px w600, letter-spacing .05em, #959AA0.
  - Number: 23 px w800, tabular figures.
- Names shrink to fit (scaleDown, floor 6.5 px) instead of ellipsis, so "EKMAN-LARSSON" shows in full.
- An incomplete last row stays left-aligned. No placeholder tiles.
- ALSO row: label "ALSO" 10.5 px w700, letter-spacing .14em, #6A6E73. Chips:
  - Height 32, radius 9, panel fill, hairline border, 13 px w600.
  - The "HC" prefix is 11 px w700 #6A6E73.

6. CAPTION BOX (_captionPreviewBox)
- Panel #181D22 with a hairline border, radius 14, padding 12/10.
- Text 13.5 px, line height 19, #D9DFE5. Max lines and behaviour unchanged.

7. KEEP MY BUTTON LOOKS
- Copy · Paste · Paste last · Clear (_captionToolsRow) and ‹ Save · FTP · Save › (_dock, _dockSaveChip, _dockPrimary): don't restyle them. Keep their current fills, borders, sizes, fonts and the FTP button exactly as they are.
- The only change: they sit on the same 14 px side margins as everything else.
- "Paste last" must stay on one line. If it wraps, shrink that label slightly (scaleDown).
- The other buttons and chips (Period, page switcher, List/Wheel, ALSO chips, verb and player tiles) keep their current look too. Only the changes in sections 2–6 apply.

8. HEADER
- Leave the layout. The counter chip shows "24" in w700 #E8EEF4 and "/ 82" in #6A6E73.
- The status dot gets a 3 px soft ring in its own colour at 15% opacity.

CHECK
- Compare side by side with design/mobile/screens/Remote polish.html on a 390 pt-wide iPhone. Grids align with the caption box, and no verb label wraps.
- A long name like Ekman-Larsson isn't cut off.
- No orange anywhere on the remote. Selected and pinned are both teal and still easy to tell apart.
- The pin badge isn't clipped on the corner tiles.
- Copy/Paste/Paste last/Clear and ‹ Save · FTP · Save › look exactly like they do today.
- Pinning, selecting, swiping pages, List/Wheel, Custom, Copy/Paste/Paste last/Clear, Save ‹ › and FTP all behave exactly as before.
- flutter analyze passes with no new warnings.
