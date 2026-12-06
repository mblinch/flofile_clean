Add a hold-for-verb LIST (instead of the wheel) to the player tiles on the remote's team pages. File: lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart (used by the phone remote and Big Picture). Reference: design/mobile/screens/Remote verb list popover.html (open it in a browser and match it).

Use this INSTEAD of "Cursor prompt - Remote verb wheel.md". Don't build both. From the wheel prompt, reuse:
- section 1 TRIGGER: hold 320 ms, haptic, fall back to today's long-press if every category is empty.
- section 4 RELEASE: release still = pin/unpin; release on an item = select player + verb.
- section 5 CATEGORIES: data, auto-pick by period/goalie, the editor and sync.
Only the visuals and the gesture geometry change.

1. OVERLAY
- Scrim over the card body (below the tab bar): rgba(6,8,10,.70). The held tile stays above the scrim and is lit: fill #16232C, 1.5 px #8FD3F5 inset border, soft #5AC8FA glow (blur ~7, 35%).
- The popover opens next to the held tile and must never cover it:
  - Prefer the side with the most room (right of the tile, otherwise left).
  - Vertically, align the first list row with the tile's top, then clamp so the whole popover stays inside the card body.
  - If neither side fits, open above or below the tile.
- Popover width: 280 (shrink to fit, min 220).

2. CATEGORY STRIP (top of the popover)
- One row of separate pieces, 26 tall, 4 px gaps: the categories in order, then a small 26×26 pencil piece.
- Piece: fill #161C21, radius 7, label 9.5 px w700 UPPERCASE, letter-spacing .08em, #7F8A93, never wrapped.
  - A thin underline inside the bottom edge: 1.5 px rgba(90,142,171,.45), inset 7 px from each side.
- Active: fill #16232C, label #E6F6FF, underline 2.5 px #8FD3F5 with a soft #5AC8FA glow.
- Finger on a piece: 1.5 px #8FD3F5 inset border plus a haptic tick. The list below swaps to that category (100 ms crossfade).
- Releasing on the pencil opens the categories editor. Releasing on any other piece closes with no change.

3. VERB LIST
- Up to 8 rows (the active category's verbs, in order), 6 px under the strip, 4 px gaps.
- Row: 31 tall, radius 8, fill #161C21, padding fromLTRB(16, 0, 12, 0).
  - Label 13.5 px w600 #C3CCD3, one line. Never truncate: shrink to 12 px if needed.
  - A thin left edge bar: 1.5 px wide, rgba(90,142,171,.55), 8 px from the top and bottom, 5 px from the left.
- Hot row: background = horizontal gradient from #5AC8FA at 38% on the left to #5AC8FA at 6% at 75% width, over #161C21.
  - Label white, w700, 14 px.
  - Edge bar 3 px #BDEBFF with a #5AC8FA glow.
- Hint pill under the list: 28 tall, fully rounded, #0E1215, 1 px rgba(90,142,171,.35).
  - "Slide to pick · up for categories", then "<Category> · slide back down to pick", then "<Surname> <verb>" with the verb in #8FD3F5.

4. GESTURE
- Track the finger from where the hold started.
- While it's within 12 px of the start: nothing is hot. A release here pins/unpins (today's behaviour).
- Once it moves:
  - If the finger is over the category strip's vertical band → category mode. The piece under the finger's x becomes active.
  - Otherwise → the hot row is the row whose vertical band contains the finger's y. Use only y, not x, so the thumb doesn't have to be over the popover horizontally.
  - Above the first row (but not in the strip) → first row. Below the last → last row.
- HapticFeedback.selectionClick() on every change of hot row or category.
- Release on a hot row → select the player AND that verb (one caption update), then close.

5. MOTION / PERFORMANCE
- Open: the popover fades and slides 6 px from the tile side over 140 ms, with rows staggered 12 ms apart. Reduce Motion: fade only.
- Draw it with lightweight widgets or one CustomPainter. It must stay at 60 fps while dragging.

CHECK
- Hold Raty (left column) → the list opens to his right and doesn't cover his tile. Hold a right-column player → it opens to the left.
- Slide down → rows light one by one with ticks. Let go on "Scores" → Raty and "scores" are selected, and the caption updates once.
- Slide up into the strip and across to GOALS → the list swaps with a tick. Slide back down and pick.
- Hold and release without moving → pin/unpin as before.
- Works on TOR and FLA, on iPhone and in Big Picture.
- flutter analyze passes with no new warnings.
