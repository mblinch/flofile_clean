Add a hold-for-verb wheel (weapon-wheel style) to the player tiles on the remote's team pages. File: lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart (used by the phone remote and Big Picture). References (open them in a browser): design/mobile/screens/Remote verb wheel.html for the wheel itself, design/mobile/screens/Remote verb wheel ring.html for the category ring layout and gaps, and design/mobile/screens/Remote verb wheel hud.html ("Separated pieces") for the final look. Match the HUD rim version. Don't use the glass look or the glowing arc line between the categories and the wheel. (Remote verb wheel categories.html is an older straight-bar version; don't use its bar.)

This is a stand-alone first step. Don't change the team page layout or the VERBS page here. The existing faves strip and quick verbs keep working. The wheel gets its own categories (section 5).

1. TRIGGER
- On a player tile (TOR or FLA page), press and hold for 320 ms.
- Light haptic (HapticFeedback.lightImpact), then open the wheel overlay.
- If every category is empty, keep today's long-press behaviour exactly (no wheel).
- A normal tap on a tile is unchanged.

2. THE WHEEL (overlay over the roster card)
- Scrim over the card body (below the tab bar): rgba(6,8,10,.72) with a light 2 px blur. The grid stays visible but dimmed.
- Wheel centred on the card body (not on the finger), so it never goes off-screen:
  - Outer radius 150, inner radius 52. Scale it down to fit if the card is narrower than 330 px.
  - 8 equal wedges, the first one at the top, going clockwise.
  - GAPS: every gap between wedges is the same 6 px wide from the inner edge to the outer edge, with straight parallel sides. Don't use an angular gap, which makes the gap wider on the outside. To build it, offset each wedge's two straight edges inward by 3 px along their normals: at radius r the edge angle moves by asin(3 / r).
  - Idle wedge: fill rgba(24,29,34,.92), 1 px stroke rgba(255,255,255,.10).
  - Label in the middle of the wedge: 12.5 px w600 #C9D0D6, wrapped to 2 lines when long, never truncated.
- Verbs: the verbs of the active category (section 5), in order, up to 8. With fewer, use that many equal wedges (minimum 3). An empty category shows a single "+ Add verbs" wedge, which opens the editor.
- Centre disc (radius 46): fill #101418.
  - Player surname 8.5 px w700, letter-spacing 1, #9FC7DB. Number 22 px w800 white.
  - Before the finger moves: a 2 px accentBright ring and a small "release = pin" (8.5 px #7FB4CF).
- Category ring around the top of the wheel (see section 5).
- Hint bar under the wheel (rounded 10, #101418 at 95%, hairline border, 12.5 px w600):
  - Before moving: "Slide out to pick · into the ring to change".
  - While the finger is in the ring: "<Category> · slide back in to pick".
  - While a wedge is hot: "<Surname> <verb in lowercase>", with the verb in #8EC8E6.
- Animation: fade and scale from 0.9 to 1 over 140 ms (fade only with Reduce Motion).

3. SLIDING
- Track the finger relative to the wheel centre.
- Once the finger is more than 40 px from the centre, the wedge in that direction becomes hot. Direction alone picks it; the finger doesn't need to be on the label.
  - Hot wedge: fill rgba(90,142,171,.42), 2 px stroke #7FB4CF, label white 13.5 px w700.
  - A 4 px teal arc on its outer edge.
  - A thin teal line from the centre toward the finger.
- HapticFeedback.selectionClick() each time the hot wedge changes.
- Moving back inside 40 px clears the hot wedge.

4. RELEASE
- On a hot wedge → select the player AND that verb (the same calls as tapping the tile, then tapping the verb), so the caption updates once. Close the wheel.
- The finger never moved more than 12 px from where the hold started → do exactly what long-press does today (pin/unpin the player). Close the wheel.
- Anywhere else (back in the centre after moving, or cancelled) → close, with no change.
- Drag-cancel and app backgrounding also close it with no change.

4b. HUD RIM LOOK (replaces any glass or flat-fill styling)
- Backdrop: the dim scrim as described (no blur needed).
- Wedges are separate solid pieces: fill #161C21, no outline, with the even 6 px parallel gaps between them so each piece reads on its own.
  - Each wedge has a thin teal arc along its OUTER edge only: radius = outer radius − 1.5, inset 2.5° from each side, 1.5 px, rgba(90,142,171,.55), round caps.
- Hot wedge:
  - Its outer arc becomes 3 px #BDEBFF with a soft teal glow behind it (#5AC8FA, 6 px wide, ~60%, blur ~4).
  - Fill: a radial gradient from transparent near the centre to #5AC8FA at ~38% at the outer edge (the glow rises from the rim inward).
  - Label white, w700, 13 px.
  - No pop-out movement. Keep the thin finger line to the hot wedge (1.2 px, rgba(159,208,234,.55)).
- Category ring: each category is its own solid piece too (fill #161C21, active #16232C), with the same 6 px parallel gaps.
  - Its label runs on the curve, and a thin arc along the piece's outer edge: 1.5 px rgba(90,142,171,.45), inset 2° from each side, round caps.
  - Active category: arc 3 px #8FD3F5 with a soft #5AC8FA glow, label #E6F6FF w800.
  - Finger on a category: the same as active, plus the haptic tick.
  - The pencil is the last small piece at the right end (same fill, no arc).
- NO arc line between the category ring and the wheel: nothing drawn in that gap.
- Centre disc: #0B0E10 with a 1.4 px #8FD3F5 ring and a faint #5AC8FA glow (blur ~4, 40%). Surname 7.5 px #9FC7DB, number 21 px w800 white.
- Hint pill: fully rounded, #0E1215, 1 px rgba(90,142,171,.35) border, verb in #8FD3F5.
- Motion: on open, fade in with the wedge rim arcs drawing on (sweep, 180 ms). The hot arc brightens over 80 ms. Reduce Motion: fade only.
- Performance: draw the whole wheel in one CustomPainter. It must stay at 60 fps while dragging.

5. CATEGORIES (the ring around the top of the wheel)
- Data: an ordered list of up to 6 categories per sport. Each has a name (max 10 characters) and up to 8 verb keys, ordered.
  - Store them in PreferencesService per sport, like getQuickVerbs/saveQuickVerbs.
  - Defaults for hockey: In-game, Goals, Pre, Post, Goalie, seeded from the existing verbs (In-game is seeded from the current quickVerbKeys).
  - Other sports get In-game, Pre, Post, seeded the same way.
- Each category can also be marked as the auto pick for a situation: Pre period, Post period, In-game periods, or Goalie selected. The defaults map Pre→Pre, Post→Post, Goalie→Goalie, everything else→In-game.
- When the wheel opens:
  - The goalie category is active if the held player is a goalie (isGoalie / position G).
  - Otherwise, the category mapped to the current period is active. Fall back to the first category.
- Category ring look (replaces any straight bar or floating pills):
  - A thin ring just outside the wheel: inner radius = wheel outer radius + 10, thickness 26, spanning 170° centred on the top (−85° to +85°).
  - Equal segments, one per category. The last small segment (15°) is the edit pencil.
  - The same 6 px parallel gaps as the wheel wedges (offset by asin(3 / r)), not angular gaps.
  - Segment fill #181D22, 1 px stroke rgba(255,255,255,.08).
  - Active category: fill #20313C, stroke #3A6076, label #CFE7F3 w700.
  - Segment under the finger: 2 px #7FB4CF stroke. Do NOT draw a line from the centre to the finger while it's in the ring. The highlighted segment is the only feedback.
  - Labels are UPPERCASE, 10.5 px w600, letter-spacing .6, #959AA0, drawn along the arc (text on the curve, centred in the segment), reading left to right and never upside down. Never truncate: if a name doesn't fit, shrink to 9 px, then ellipsize.
  - Wheel: outer radius about 124, inner 46, so wheel + ring + hint fit in the card (scale everything down together on narrow cards).
- Wedge labels: split long verbs at natural points ("Goes to / the Net", "Celebrates / a Goal", "Guards / the Net") with 14 px line spacing. The hot wedge also gets a 3.5 px bright arc (#9FD0EA) on its outer edge, and the centre ring turns accentBright.
- Switching while holding:
  - When the finger moves past the wheel's outer edge into the ring, the category segment under it becomes active (2 px #7FB4CF stroke).
  - The wheel swaps to that category's verbs (100 ms crossfade) with HapticFeedback.selectionClick().
  - No wedge is hot while the finger is in the ring. Sliding back into the wheel picks wedges from the new category.
  - Releasing on the pencil segment opens the categories editor.
- A second finger can also tap a ring segment to switch.
- Releasing on a category segment → close, with no change.
- Editor (adjusting categories):
  - Add "Wheel categories" to the faves/quick-verb picker (_QuickVerbPickerDialog), and the pencil segment at the right end of the ring.
  - The editor lists the categories: rename, reorder (drag), add (max 6), delete (confirm), and set which situation each is the auto pick for.
  - Tap a category to choose and order up to 8 verbs, from the full verb list with search.
- Sync: send the categories in the remote session state (`wheelCategories`) so the phone and the Mac share them. Edits on either side update both, the same way quickVerbs syncs today.

6. REMOTE / MAC
- The wheel is local UI on the phone or in Big Picture. Selecting player + verb goes through the existing commands, so the Mac updates as usual. No protocol changes.

CHECK
- Hold Matthews in period 1 → the wheel opens on In-game, and Matthews 34 sits in the centre. In Pre it opens on Pre. Hold a goalie and it opens on Goalie.
- Slide out into the ring onto "GOALS" → the wheel swaps to the Goals verbs with a haptic tick. Slide back in and pick "Scores".
- The ring labels follow the curve, are evenly spaced, and never overlap or render upside down.
- Let go on a wedge: Matthews and the verb are both selected, and the caption updates once.
- The categories editor can rename, reorder, add and delete categories and choose their verbs. Changes persist per sport and sync phone ↔ Mac.
- Hold and let go without moving: the player pins/unpins like before.
- Slide out then back to the centre and let go: nothing changes.
- Works on TOR and FLA. Fits on a 390 pt iPhone and in Big Picture. Reduce Motion is respected.
- flutter analyze passes with no new warnings.
