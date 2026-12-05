Make the 10 quick verbs at the top of the VERBS page compact. File: lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart (the quick-verbs/faves block above the A–Z list; used by the phone remote and Big Picture). Reference: design/mobile/screens/Remote quick verbs.html (open it in a browser and match it).

This replaces the earlier "Remote faves" prompt. Don't apply that one.

LOOK ONLY. Keep:
- which verbs are quick verbs (up to 10) and their order
- tap to select, long-press to pin
- how quick verbs are added, removed and edited

1. REPLACE THE 2×5 BOXES WITH ONE ROW OF WORDS
- Remove the two rows of fixed-width boxes, which cut names off ("Goes to the …").
- Add one strip of words, always CENTRED:
  - A Wrap with alignment: WrapAlignment.center and runAlignment: WrapAlignment.center, crossAxisAlignment center, so every line is centred horizontally whether there are 2 quick verbs or 10.
  - First item: a filled STAR icon (PhosphorIconsFill.star, 14 px, #7FB4CF, soft glow 0 0 8px rgba(127,180,207,.5)) with 4 px after it. It's part of the centred wrap, so it stays just before the first word (no fixed letter column).
  - Then the quick verbs, using the same word widget and style as the A–Z rows:
    - 14.5 px w500 #DDE3E8, padding 4×7, radius 7.
    - A "·" separator (#3E464D) attached to the end of each word, none after the last. A line never starts with a dot.
    - NEVER truncate or ellipsize a name.
  - "+ Add" (see 3) is the last item in the same centred wrap.
- Strip: padding symmetric(horizontal 10, vertical 7), background rgba(90,142,171,.06), 1 px bottom border rgba(255,255,255,.07).
- Ten typical verbs should fit in about two lines (~64 px) at the remote's normal width.

2. SELECTED / PINNED (same as the A–Z words)
- Selected: fill accentSoft #20313C, inset 1 px accentBright #5A8EAB, text #CFE7F3.
- Pinned: inset 1 px #3A6076, plus the 14 px teal pin badge on the top-right, not clipped (Clip.none).

3. ADDING
- When fewer than 10 quick verbs are set, put a small dashed "+ Add" at the end of the words:
  - 13 px w600 accentBright, 1 px dashed rgba(90,142,171,.45), radius 7, padding 4×8.
  - Tapping it opens the existing quick-verb picker/editor.
- Hide it once all 10 are set. Editing existing quick verbs works as it does today.
- With no quick verbs set, the strip shows just the ★ and "+ Add".

CHECK
- On the remote and in Big Picture, all 10 quick verbs show their full names in about two lines, roughly half the height of the old two rows of boxes.
- Every line of quick verbs is centred, with 1, 6 or 10 set, and on narrow and wide panels.
- Selected and pinned are teal, and the badge isn't clipped.
- "+ Add" appears only when there's room, and opens the picker.
- Tap and long-press work as before.
- flutter analyze passes with no new warnings.
