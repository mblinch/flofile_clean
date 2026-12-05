Tidy the caption box on the phone remote. File: lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart, _captionPreviewBox(). Reference: design/mobile/screens/Remote caption box.html (open it in a browser and match it).

LOOK ONLY. Keep the TextField, its controller/focus, onChanged/_onCaptionEdited, the Done-key dismiss, _personalityLabel(), A A size stepping (_stepCaptionFont + prefs), the drag-to-resize and double-click reset (_captionBoxHeight + _persistCaptionBoxHeight), the min/max heights and the focus height boost exactly as they are.

1. ONE HEADER ROW (replace the "CAPTION" row + the separate Personality row)
- A single Row, height 24, with 7 px below it before the text.
- Left side, plain text (no background, no icon):
  - When showPersonality is true: "PERSONALITY" as a label (10.5 px w700, letter-spacing 1.2, #6A6E73).
    - Then 8 px gap, then the name in 13 px w600 #E8EEF4, one line with ellipsis, wrapped in Flexible so a long "Name; Name" list ellipsizes.
    - Empty personality shows "—" in #6A6E73.
  - When showPersonality is false: nothing on the left. Remove the "CAPTION" title completely; the row only holds A A on the right.
- Right side: AaTextSizeControl(height: 24), pushed right with a Spacer. Same callbacks and enabled logic.
- Remove the separate "Personality ·" row entirely. It now lives in this header row.

2. CAPTION TEXT (TextField style)
- fontWeight w400 (was w500), colour #E2E7EC (was #D9DFE5), height 1.42 (was 1.35).
- Font size still comes from _captionFontSize. Cursor colour unchanged.

3. BOX
- Padding fromLTRB(12, 9, 12, 16). The extra bottom padding is room for the grip.
- Unfocused: panel fill, 1 px border rgba(255,255,255,.07), radius 14.
- Focused: keep the 1.5 px MobileDesign.accent border, plus a soft outer glow BoxShadow(color: accent at 15%, spreadRadius 3, blurRadius 0).
  - Use a box that doesn't grow when the shadow appears. The shadow mustn't change layout.

4. RESIZE GRIP: MOVE IT INSIDE THE BOX
- Remove the 14 px grip row under the box.
- Put the grip inside the box: a Stack over the box content, aligned bottomCenter, 5 px from the bottom edge.
  - The pill is 36×4, radius 2, colour #353C43.
- Keep a generous hit area: a 44×16 transparent GestureDetector centred on the pill. Same onVerticalDragUpdate / onVerticalDragEnd / onDoubleTap handlers, the resizeUpDown cursor and the tooltip.
- The visible box height should stay what boxH says. The 14 px that the old grip row used now goes to the caption, so the layout below doesn't move.
- Make sure the grip's hit area doesn't block taps into the TextField's last line. Only the 44×16 zone captures the drag.

CHECK
- With a player selected: one header row (PERSONALITY + the name as plain text on the left, A A on the right), then the caption.
- There is no "CAPTION" title anywhere in the box. With the Personality field off, the header row shows only A A.
- Two players: shows "Name; Name" and ellipsizes if long.
- The caption text is regular weight. A A still changes size and remembers it.
- Dragging the grip still resizes, and double-click/tap still resets. Tapping the text still places the caret and opens the keyboard. Done still dismisses.
- Nothing below the caption box shifts compared to today at the same saved height.
- flutter analyze passes with no new warnings.
