Show pins under their own tab in the roster/verbs card. File: lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart (the TOR · VERBS · FLA tab bar and the current centred pinned-verb row). This is used by Big Picture and the phone remote. Reference: design/desktop/Big Picture pinned under tabs.html (open it in a browser and match it).

Keep all pin behaviour exactly as it is: long-press to pin/unpin, what a pin does to captions, and syncing with the Mac/remote. Only change where and how the pin is shown.

1. REPLACE THE CENTRED PINNED ROW
- Remove the current row that shows the pinned verb centred under the tabs.

2. PIN ROW UNDER THE TABS, ALIGNED TO EACH TAB
- Directly under the tab bar, add a slim pin row: height 30, the same horizontal padding (6) and gap (2) as the tab bar, so its three cells line up exactly under TOR, VERBS and FLA.
  - Background rgba(90,142,171,.05), 1 px bottom border rgba(255,255,255,.07).
- Cell contents:
  - Under the home tab: the pinned player, if they're on the home team.
  - Under VERBS: the pinned verb (pinnedVerb, or the pinned custom verb).
  - Under the away tab: the pinned player, if they're on the away team.
  - Empty cells stay blank.
- Show the row only when at least one pin exists. Animate its height in/out (150 ms) so nothing jumps abruptly.
- The pins show on every page (TOR, VERBS, FLA), not just the page they belong to.
- The tab bar itself is unchanged (same height as the Period row).

3. PIN CHIP (centred in its cell, max width = the cell)
- Height 24, radius 7, padding fromLTRB(8, 0, 5, 0), fill accentSoft #20313C, inset 1 px #3A6076 border.
- Contents, in order:
  - Filled push-pin icon 12 px #7FB4CF.
  - For players: the number in #7FB4CF w700, then the surname.
  - Label 12.5 px w600 #CFE7F3, one line with ellipsis.
  - A small × (10 px bold, #7FB4CF) at the end.
- Tap × → unpin (the same call as long-pressing the pinned item).
- Tap the chip → switch to that tab (animate the PageView there).
- No gold or orange.

4. KEEP THE IN-LIST MARKERS
- The pinned player tile and the pinned verb still get their teal corner pin badge and the #3A6076 border in the grid/list, as specified in the earlier prompts.

CHECK
- Pin a home player and a verb: "📌 34 Matthews ×" sits under TOR, "📌 Skates ×" sits under VERBS, on all three pages.
- Pin an away player: the chip appears under the away tab instead.
- Unpin everything: the pin row disappears smoothly. The tab bar and the content below don't jump.
- × unpins. Tapping a chip jumps to its tab. Pins stay in sync with the Mac and the phone remote.
- flutter analyze passes with no new warnings.
