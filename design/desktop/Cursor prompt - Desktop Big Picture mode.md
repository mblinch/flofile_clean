Add a "Big Picture" layout mode to the desktop caption screen. Match ~/Downloads/Desktop Big Picture Mode.html (preview: "Desktop Big Picture Mode preview.jpg"). Use the existing Nocturne tokens (FfTokens.nocturne*) — the mock's colours are the same values.

GOAL: photo big, caption readable underneath, thumbs along the bottom. Rosters, verbs and the Firebar are hidden. It's for working off the phone remote (phone picks players/verbs, Mac shows the result) or just reviewing frames. It is a layout of the SAME session: same controller, same current frame, same caption, same edit session. Nothing is rebuilt or reloaded when switching.

Files to start from: lib/screens/caption_v2/caption_v2_screen.dart (layout + _UnifiedTitleBar / _TopChrome / _TitleRemoteReadyButton), layout/photo_column.dart, layout/caption_v2_photo_actions.dart (IPTC / Edit), widgets/frame_status_dot.dart, caption_v2_shortcuts.dart.

1. STATE
   - Add `enum DesktopLayoutMode { captioning, bigPicture }` and a ValueNotifier on the screen state. Persist the last choice in the existing prefs, but always start a NEW session in captioning.
   - Desktop only. On the phone UI (_phoneUi) this mode doesn't exist.

2. TITLE BAR
   - Add a two-segment toggle "Captioning | Big Picture" (icons: squares-four / frame-corners, 12px w600, shared segmented style: selected = accentSoft fill + 1px accent ring) next to the existing view buttons on the right, plus a small "B" key hint.
   - When the remote is connected, the remote button reads "Remote connected · <device>" with the green dot (keep its current behaviour otherwise).

3. SHORTCUT
   - B toggles the mode, only when no text field has focus and no popover/dialog is open (the burst popover uses ⌘B — don't touch that). If plain B clashes with player-code / verb typing in the key handlers, use ⇧⌘B instead and update the hint.

4. BIG PICTURE LAYOUT (top to bottom, full window width, no side panels)
   a. STAGE (Expanded): background #0B0D0F, padding 14 70 12. Current photo centred, BoxFit.contain, radius 3, soft shadow. Use the same preview widget/orientation/grade path as photo_column.dart (OrientedFilePreview + edit-session adjustments) so edits show.
      Overlays on the stage:
      - top-left pill: clock icon + "6:29:47 PM · ISO 5000 · 1/4000 · f/2.5 · 20mm" (the existing shot-info string), 26px tall, rgba(16,19,21,.72) + blur, 1px rgba(232,238,244,.1) ring, 12px w600 text2.
      - top-right pill: "1 / 82".
      - prev / next circles 44px at the left/right edges, vertically centred (same actions as the arrow keys).
      - bottom-right: IPTC and Edit buttons (28px, the existing actions from caption_v2_photo_actions.dart).
   b. CAPTION BAND: panel background, 1px top hairline, padding 14 18 14 22. Row:
      - Left (Expanded): header row "CAPTION · <personality name>" (10.5px w700 tracked textMuted, name 12.5px w600 text) and, on the right of that row, "ᛒ Set from phone · just now" in accentBright 11.5px — shown only when the last caption change came from the remote (fade it after ~10 s). Below: the caption text at 19px / 28px line height, w500, with the same token underlines and the verb in warm as the normal caption view. Read-only here; double-click the caption → switch to Captioning with the caption field focused.
      - Right (250px): the period row (shared style, 28px buttons) on top, then a row: "‹" previous-save square (44px) + primary "Save ⌘↵ ›" (44px, the primary gradient). Same Save & next / Save & previous actions as the normal view.
   c. THUMB STRIP: 118px tall, bg, 1px top hairline, padding 0 14.
      - Left block (92px): frame count (18px w700) + "frames" + "✓ N sent" in ok green.
      - Horizontal ListView of thumbs, 86px tall, landscape 128px wide, verticals 62px wide (keep orientation), radius 6, time label bottom-left (9.5px w700 white with shadow), status dot top-right using the EXISTING FrameStatusDot (don't invent new colours). Current frame: 2px accentBright ring + soft glow, and the list auto-scrolls to keep it centred. Tap → controller.goToIndex(i). Fade the right edge.
      - Right: sort and filter icon buttons (30px), opening the same sort/filter as the grid in the normal view.

5. REMOTE
   - All remote commands keep working exactly as now; the caption band and strip update live as the phone sends them.
   - Add a setting under Preferences → Application: "Switch to Big Picture when the remote connects" (default off). When on, connecting switches to Big Picture and disconnecting switches back.

6. CHECK
   - Toggle back and forth on a frame mid-caption: frame, caption, selection and unsaved edits are unchanged.
   - Save ⌘↵ in Big Picture advances, the strip follows, the caption updates.
   - Vertical frames fit the stage without cropping; window resizes keep the photo contained.
   - flutter analyze passes with no new warnings.
