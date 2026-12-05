Group the Big Picture right panel into three clear areas. The panel is MobileBluetoothRemotePage in local mode (lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart). Reference: design/desktop/Big Picture panel grouping.html (open it in a browser and match it).

These changes also apply to the phone remote, since it's the same widget. That's intended.

LOOK AND LAYOUT ONLY. Don't change any behaviour or callbacks:
- period selection
- page swiping between TOR / VERBS / FLA and the per-tab edit pencils (onEditRosters / onEditVerbs)
- roster and verb taps, long-press pins
- ALSO chips
- Copy / Paste / Paste last / History / Refresh, ‹ Save / FTP / Save ›
- caption editing, A A size, caption resize
Keep the existing button looks (fills, borders, sizes) for the tools row and the Save/FTP dock. If the Remote design polish or caption box prompts have already been applied, keep those changes and build on them.

Layout in _connectedBody: a Column with
- the scrollable/flexible content (caption card + roster card) with 12 px padding and a 12 px gap between the cards,
- then the action dock pinned at the bottom.

1. CAPTION CARD OWNS THE PERIOD (_captionPreviewBox + _periodRow)
- Put _periodRow inside the caption card as its footer.
- The card is one Container: panel #181D22, 1 px border rgba(255,255,255,.07), radius 14, Clip.antiAlias (see section 4).
  - Top: caption header bar (CAPTION, A A, the pencil caption-style button, Freeform). Keep the pencil icon on the caption-style button.
  - Middle: the caption body (Personality line + caption + grip).
  - Bottom: the period footer.
- Period footer:
  - Height 36 (same as the tab bar), padding fromLTRB(14, 0, 6, 0), white at 3% over the card, 1 px top border rgba(255,255,255,.07).
  - "PERIOD" label (10–10.5 px w700, letter-spacing .14em, #6A6E73), then the period segments filling the rest. No separate track box: the segments sit directly on the footer.
  - Selected segment: accentSoft #20313C fill, inset 1 px #3A6076 border, radius 7, height 26.
  - Half/quarter toggles (_HalfQuarterToggle) and football variants go in the same footer.
- Caption resize: dragging still changes only the caption body height. The footer stays fixed.

2. ROSTER CARD OWNS ITS TABS (_mainSwitch + _rosterScreen / _verbsScreen + _alsoRow)
- One card (same 1 px border and radius 14, Clip.antiAlias) that fills the remaining height (Expanded).
  - Its body is the grey box colour, with chips one step lighter (see section 4).
- Top: the TOR · VERBS · FLA switch becomes the card's tab bar, built exactly like the period footer so the two rows match:
  - Same height (36), same padding (0 6), white at 3% over the card, 1 px bottom border rgba(255,255,255,.07). No dividers between tabs.
  - Each tab is a 26 px tall segment, radius 7, filling its third.
  - The selected tab uses exactly the same style as the selected period segment: accentSoft #20313C fill, inset 1 px #3A6076 border. No underline.
  - Labels: the same font, size and weight as the period buttons, but bold w700 with letter-spacing .08em, uppercase, centred. Colours: #959AA0 inactive, #E8EEF4 active.
  - Keep each tab's edit pencil where it is today: at the right edge of each tab segment, 10 px in, vertically centred, current size, #6A6E73, same onTap. The label stays centred in the tab.
  - Keep the existing selected-verb / pinned indicators on the VERBS label.
- Below: the PageView content (player grid / verb list) with 10 px padding inside the card.
- The ALSO row moves inside the same card at the bottom (padding 0 10 10). Its chips share the width equally.
- Remove the separate pager dots if they're still there.

3. ACTION BUTTONS GET THEIR OWN AREA (_captionToolsRow + _dock)
- A dock pinned to the bottom of the panel, outside the scroll area, full panel width.
  - Background #0B0E10, 1 px top border rgba(255,255,255,.07), padding fromLTRB(12, 10, 12, 12), 8 px between its two rows.
  - Row 1: the tools row (Copy · Paste · Paste last · History · Refresh).
    - Give the whole row a background: one bar, height 36, fill panel #181D22 (same grey as the boxes), 1 px border rgba(255,255,255,.07), radius 10.
    - The five buttons sit evenly spaced inside it, keeping their current icon and label styles.
    - Remove the divider line between Paste last and History.
  - Row 2: ‹ Save · FTP · Save › with their current look.
  - On the phone, respect the bottom safe area inside this dock.
- The roster card ends 12 px above the dock.

4. DARK BEHIND THE BOXES, GREY BOXES
- The panel background (the space around and between the boxes, and behind the bottom dock) is near-black #0B0E10.
- The boxes themselves keep a grey fill: panel #181D22, 1 px border rgba(255,255,255,.07), radius 14.
- Bars inside the boxes (the caption header, the period footer, the roster tab bar) are white at 3% over the box.
- Player and verb chips and the ALSO chips inside the roster box are #242B32, one step lighter than the box, so they stand out.

5. SPACING
- 12 px around the content and between the two cards. Nothing touches the panel edges.

CHECK
- Big Picture on desktop matches the reference:
  - Caption card with the period footer.
  - Roster card with tabs on top (the same height and selected style as the period row) and ALSO inside.
  - Dark #0B0E10 behind and between the grey boxes.
  - Separate bottom dock with the tools and Save/FTP.
- Resizing the caption still works. Changing the period, switching tabs (tap and swipe), the edit pencils, pins, ALSO, all tools and Save/FTP behave as before.
- The phone remote gets the same grouping and still fits on an iPhone without the dock covering the grid.
- flutter analyze passes with no new warnings.
