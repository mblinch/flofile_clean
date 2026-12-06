Clean up the desktop Captioning layout (caption box, toolbar and the three TOR / VERBS / FLA panels). Reference: design/desktop/Desktop captioning clean.html (open it in a browser and match it).

LOOK AND LAYOUT ONLY. Every feature stays and works the same:
- caption editing and match highlights/tips
- A A size, caption style, Freeform
- period, editor's note
- Save ‹ ›, Copy / Paste / Paste last / History, Firebar ⌘K (its own line), FTP target (the toolbar Refresh button is removed on purpose)
- search, faves, pins, CMD+click pinning, text size and settings per panel
- add player, ALSO chips, custom verb
- all keyboard shortcuts
Nothing else is removed (only the toolbar Refresh button goes); some controls move into a ⋯ menu.

Likely files:
- lib/screens/caption_v2/widgets/caption_strip.dart (caption box)
- lib/screens/caption_v2/caption_v2_screen.dart (toolbar row)
- lib/screens/caption_v2/layout/caption_v2_firebar_menu.dart (Firebar field)
- lib/screens/caption_v2/layout/roster_column.dart (TOR/FLA panels)
- lib/screens/caption_v2/layout/verbs_column.dart and verb_index_panel.dart (VERBS panel)

If "Cursor prompt - Desktop caption box polish.md" was applied, keep it. This prompt matches it.

1. CAPTION BOX
- Header bar (38 tall, white 2.5% over the card, hairline under it):
  - Title on the left styled EXACTLY like the Firebar field text: the pencil icon (15 px, accentBright #5A8EAB, the same icon colour as the Firebar flame) then "Caption" in sentence case, 13 px, w400, the same muted grey as the Firebar placeholder text, 8 px gap. No uppercase, no letter-spacing.
  - The pencil sits beside the title and is the caption-style button (same action as the old pencil chip: tap/click opens caption style). Remove the separate pencil chip from the right side.
  - On the right: A A and Freeform, 26–30 px chip buttons.
- Body:
  - The PERSONALITY label + name, then the caption at its current size, weight w400, colour #E2E7EC, line height 1.45.
  - REMOVE the permanent underlines under matched words. Show a match's underline/tint only while hovering that word, and keep the tooltip.
  - Keep any colour that marks problems (e.g. unmatched text).
  - Resize grip inside the bottom edge.
- Footer bar (42 tall, same tint, hairline above): the PERIOD label and segments on the left, then EDITOR'S NOTE and its dropdown on the right.

2. FIREBAR (its own line) + TOOLBAR
- Firebar keeps its own full-width row directly under the caption box:
  - 36 tall, panel fill #181D22, hairline border, radius 10.
  - A fire icon in accentBright, the placeholder "Firebar" in #6A6E73, and a ⌘K key hint on the right.
  - Same behaviour as today (click or ⌘K opens it). Only the styling changes, to match the toolbar.
- Toolbar row under it (all 36 tall, 8 px gaps), left to right:
  - "‹ Save" button.
  - One grouped bar holding Copy · Paste · Paste last · History (panel fill, hairline border, radius 10, no dividers between them).
  - REMOVE the Refresh button from this toolbar.
  - The main "Save ⌘↵ ›" button (the existing primary style), right next to the group (8 px gap, no extra space).
  - Flexible space.
  - The FTP target button ("☁ Photoshelter"). The refresh-FTP icon button moves into this button's menu.

3. PANELS (TOR · VERBS · FLA)
- Each panel is one card (radius 14, hairline border). Body background #101418.
- One header per panel (42 tall, white 2.5% tint, hairline under):
  - Teams: the team code 16 px w800, then a small "HOME" / "AWAY" label (10.5 px w700, letter-spacing .12em, #6A6E73).
  - Verbs: "VERBS" 13 px w800, letter-spacing .12em.
  - On the right, exactly three 28 px icon buttons: search, faves (star), and ⋯.
  - The ⋯ menu holds what used to clutter the header: text size (A A), panel settings (gear), and the "CMD+click to pin" hint/toggle.
- Pins: the pinned verb shows as a small chip right after "VERBS" in its header ("📌 Skates ✕"). A pinned player shows the same way after the team code ("📌 34 Matthews ✕").
  - Chip: 24 tall, #20313C fill, inset 1 px #3A6076, 12 px w600 #CFE7F3. ✕ unpins.
  - Remove the old pin icons floating over words and tiles. Keep the tile/word outline for the pinned item.

4. ROSTER GRIDS
- Remove the jersey-range labels and lines ("3–20", "22–28", …). Keep the number order.
- Tiles: #1F262D, radius 10, 6 px gaps.
  - Name: 9.5 px w700 uppercase, shrinking to fit, never "…".
  - Number: 27 px w800. G goalie tag as now. Selected = teal.
- "+ Player": a quiet dashed tile (1 px dashed rgba(255,255,255,.12), no fill, 12 px w600 #6A6E73) at the end of the grid.
- ALSO row: four equal chips, never truncated. Show the coach as "HC" plus the surname only (e.g. "HC Berube"), with the full name in a tooltip.

5. VERBS PANEL
- Remove the separate faves block at the top of the list. Faves get NO special colour or highlight in the list: they look like every other verb. The star button in the header still opens faves editing (and any faves shortcuts keep working).
- The A–Z list matches the phone's verbs page:
  - Full-width rows, white glowing letters in a 34 px column.
  - Alternating row shading (white 3.5%), no divider lines.
  - Words 16 px w500 with "·" attached to the end of each word.
  - Selected = teal fill + accentBright border. Pinned = #3A6076 outline.
- Custom: a "CUSTOM" label plus a dashed "+ Custom verb" field at the bottom (same behaviour as today).

CHECK
- The screen reads calm: one header per panel with three icons, no range labels, no underlines in the caption, a Firebar line and one toolbar row.
- Everything that moved into ⋯ still works: text size, settings, the pin hint.
- Firebar is on its own line, restyled, and opens by click and with ⌘K.
- The faves block is gone and faves look like normal verbs (no teal). The star still edits them. Pins show as header chips and ✕ unpins.
- Coach and ALSO chips are never truncated.
- All shortcuts and the Bluetooth remote behave as before.
- flutter analyze passes with no new warnings.
