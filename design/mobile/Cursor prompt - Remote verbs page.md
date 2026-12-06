Redo the VERBS page (List view) of the remote. File: lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart. It's used by the phone remote and Big Picture. Reference: design/mobile/screens/Remote verbs page.html (open it in a browser and match it).

This replaces the earlier verb-list, quick-verbs and pins-under-tabs prompts for this page. Don't apply those. Only the VERBS page List view and the new pin row change. The team pages, the Wheel view and Custom stay as they are.

Keep all behaviour:
- tap to select, long-press to pin/unpin
- what pins and faves are, and how faves are edited
- sorting and grouping by letter
- syncing with the Mac

1. ONE FULL-WIDTH A–Z LIST (replaces the two-column grouped boxes)
- A single column. Each letter group is one full-width row:
  - Row: padding fromLTRB(0, 2, 8, 2). Every other row (2nd, 4th, …) gets a background of white at 3.5%. No boxes, no divider lines.
  - Letter: a fixed 28 px column, centred, aligned to the first line. Keep the current white letters with their white glow, at 14 px w800.
  - Words: a Wrap of the verbs.
    - 13.5 px w500 #DDE3E8, padding 2.5×5, radius 6.
    - A "·" separator (11 px w700 #3E464D) attached to the END of each word (word + dot as one no-wrap unit), none after the last, so a wrapped line never starts with a dot.
    - Never truncate a verb.
- If the list is taller than the space, it scrolls. Don't shrink the text below 13.5 px to force a fit.

2. FAVES INSIDE THE LIST (remove the faves strip from this page)
- Remove the faves/quick-verbs strip at the top of the VERBS page.
- Verbs that are faves show in their normal A–Z spot, in teal #8EC8E6 w600.
- The faves data and editing are unchanged. A later prompt will put the faves strip on the team pages.

3. SELECTED / PINNED IN THE LIST
- Selected: fill accentSoft #20313C, inset 1 px accentBright #5A8EAB, text #CFE7F3.
- Pinned: inset 1 px #3A6076 outline. Its chip also shows in the pin row (section 4).
- No orange or gold anywhere.

4. PIN ROW UNDER THE TABS (all pages, not just VERBS)
- Directly under the TOR · ⚡ · FLA tab bar, add a slim pin row:
  - Height 30. Same horizontal padding (6) and gap (2) as the tab bar, with three equal cells, so each cell sits exactly under its tab.
  - Background rgba(90,142,171,.05), 1 px bottom border rgba(255,255,255,.07).
- Cell contents:
  - Under the home tab: the pinned player, if they're on the home team.
  - Middle cell: the pinned verb (pinnedVerb, or the pinned custom verb).
  - Under the away tab: the pinned player, if they're on the away team.
  - Empty cells stay blank.
- Chip, centred in its cell, max width = the cell:
  - Height 22, radius 6, padding fromLTRB(7, 0, 5, 0), fill #20313C, inset 1 px #3A6076.
  - Contents: a filled push-pin icon 10 px #7FB4CF, then the label (11.5 px w600 #CFE7F3, one line with ellipsis), then a small ✕ (8.5 px, #7FB4CF).
  - For players, the label is the number in #7FB4CF w700, then the surname.
- Tap ✕ → unpin (the same call as long-press on the pinned item). Tap the chip → switch to that tab (animate the PageView).
- Show the row only when at least one pin exists. Animate its height in/out over 150 ms.

5. TAB BAR
- Unchanged (TOR · ⚡ · FLA, same height as the Period row).

CHECK
- On a 390 pt iPhone the VERBS page is one full-width list:
  - Most letters fit on one line, and P and S wrap without a line starting with "·".
  - The white glowing letters line up in one column, with alternating row shading.
- There's no faves strip on the VERBS page, and faves show in teal in the list.
- Pin a player and a verb: chips appear under TOR and under the middle tab, on every page.
  - ✕ unpins. Tapping a chip jumps to its tab.
  - With nothing pinned, the row disappears smoothly.
- Selected is a teal fill and pinned is a teal outline. Everything syncs with the Mac as before.
- flutter analyze passes with no new warnings.
