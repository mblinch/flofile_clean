Polish the desktop caption box. Reference: design/desktop/Desktop caption box.html (open it in a browser and match it).

FILES
- lib/screens/caption_v2/widgets/caption_strip.dart:
  - _CaptionPanel (the header and box)
  - _PersonalityBar (the inline personality editor)
  - _CaptionEditor / _captionBody (the text style)
- lib/screens/caption_v2/widgets/freeform_pill.dart: FreeformPill (button style only).
- lib/screens/caption_v2/caption_v2_screen.dart: the caption resize grip around line 3737 (the resizeUpDown MouseRegion under the box).

LOOK ONLY. Keep every callback and behaviour as is:
- onTap (Edit caption style)
- the AaTextSizeControl stepping and saved size
- _PersonalityBar editing and onPersonalityChanged
- headerActions / FreeformPill and onFreeformToggle
- multiWriteCount and its yellow alert
- the caption editor, its highlights and provenance tips
- fillHeight
- dragging and resetting the caption height
- the compact strip (_CompactCaptionStrip): leave it alone

1. ONE BOX WITH A HEADER BAR
- Keep a single box (the decorated Container). Don't add any outer wrapper or second box.
- Make the box Clip.antiAlias with the same radius.
- Inside it, a Column with the header bar on top, then the body.
- Header bar: full width of the box, height 42, padding fromLTRB(14, 0, 8, 0).
  - Background white at 2.5% over the box fill, with a 1 px bottom border rgba(255,255,255,.07).
  - When multi: background #F5D000 at 7% and bottom border #F5D000 at 25%.
  - Left: "CAPTION" (11 px w700, letter-spacing .14em, #959AA0).
    - When multiWriteCount ≥ 2, show the existing multiLabel there instead (uppercase, #F5D000, letter-spacing .08em).
  - Right, pushed right with a Spacer, gap 6, all 28 px tall, radius 7, fill chip #1E242A:
    1. AaTextSizeControl(height: 28), each half 30 px wide.
    2. The caption-style button (today's pencil next to CAPTION):
       - A 28×28 icon button keeping its current pencil icon (PhosphorIconsRegular.pencilSimple) at 14 px, colour #959AA0 (#E8EEF4 on hover).
       - Same tooltip "Edit caption style" and onTap.
    3. headerActions (FreeformPill). Restyle FreeformPill so it matches:
       - Height 28, radius 7, padding 10 horizontal, chip fill, no outline.
       - Pencil icon 14 px #959AA0, label "Freeform" 12.5 px w600 #C9D0D6.
       - When active: fill accentSoft #20313C, inset 1 px #3A6076 border, label #CFE7F3, icon accentBright.
       - Keep the hint/tooltip logic.
- Body: padding fromLTRB(14, 11, 14, 20).
  - First line, only when the personality bar is shown (headerTrailing != null): height 20, 6 px below it.
    - "PERSONALITY" label (10.5 px w700, letter-spacing 1.2, #6A6E73), 8 px gap, then the _PersonalityBar in Flexible. Restyle the bar:
      - At rest: plain text 13.5 px w600 #E8EEF4, one line with ellipsis, no box.
      - Editing: the same text inside a 24 px tall field, fill #262D35, inset 1 px accentEdge #3A6076 border, radius 6, padding 6 horizontal. The caret is accentBright.
      - Same keyboard and commit behaviour as now.
  - Then the caption.
  - With the personality bar hidden, the body is only the caption.
- Remove the old CAPTION row and the old separate SizedBox(height: 22) personality row.
- fillHeight: the header bar is fixed height and the body takes the Expanded space.

2. CAPTION TEXT
- In _captionBody and _CaptionEditor: fontWeight w400, colour #E2E7EC, height 1.42 (was 1.32). Update the lineHeight maths that uses 1.32 (fixedCaptionLines) to use the same 1.42.
- Find out why the caption currently renders semi-bold. Check t.captionStyle overrides, the rich-text spans in _CaptionEditor (highlight, verb and provenance spans) and any default TextStyle merge.
  - Make the base text w400.
  - Highlight spans may stay w600 so they still stand out.

3. BOX
- No padding on the box itself (the header bar and body set their own). Radius FfTokens.radiusCard, fill t.surface.
- 1 px border rgba(255,255,255,.07), plus the existing 1.5 px yellow border and tint when multi.
  - Keep a constant border width so the box never changes size between states (same reason as the existing comment).

4. RESIZE GRIP
- Move the grip from under the box (caption_v2_screen.dart, around line 3737) to inside the box body: Stack, bottomCenter, 6 px up.
  - Pill 36×4, radius 2, #353C43.
- The 44×16 transparent hit area keeps the same drag, double-click reset, cursor and tooltip.
- The overall layout height must not change: the height the grip row used to take goes to the box.
- Make sure the grip's hit area doesn't block clicks on the caption's last line.

CHECK
- Normal: one box. A header bar inside the top of it (CAPTION on the left, A A · pencil · Freeform on the right), then PERSONALITY + name and the caption in regular weight.
- Clicking the name edits it in place, and Enter/blur commits as before.
- Apply to several photos: the header bar reads APPLYING TO N PHOTOS and tints yellow, the box gets the yellow border, and nothing jumps in size.
- Freeform on/off looks right. The pencil opens caption style.
- A A still resizes and remembers. The grip still drags and resets.
- The box keeps the same total height as today. Nothing below it moves.
- flutter analyze passes with no new warnings.
