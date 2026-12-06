Polish the desktop account menu (the ☰ menu in the top chrome). Reference: design/desktop/Account menu.html (open it in a browser and match it). Look and grouping only: every item keeps its current action, conditions (signedIn, actuallyAdmin, adminOn, macOS-only window sizes, onNewSession / desktopLayoutMode null checks) and shortcuts.

File: lib/screens/caption_v2/caption_v2_screen.dart, the account menu's menuChildren (header with avatar / name / email / "Synced", Settings…, Account & billing…, Report a problem…, Keyboard shortcuts, Admin mode, Admin tools…, Desktop / Mobile, window sizes, New session…, Info Layout / Visual Layout, Switch account, Sign out). Use existing FfTokens; add a token only if one is missing.

1. MENU
- Width 296, radius 14, 6 px inner padding, the existing menu background and hairline border, a soft drop shadow.
- Dividers: 1 px nocturneLn, 5 px vertical margin, 4 px side inset. Dividers only between the groups listed in section 3.

2. HEADER (signed in)
- Avatar 34 px (currently 28), initials 11.5 px w800. Keep the small dot on the avatar if it shows a state (it is gold today): make it accentBright #5A8EAB instead of gold, same logic.
- Name 13.5 px w600, email 11.5 px nocturneT2, ellipsis.
- "Synced" becomes a pill: 10.5 px w600 sessionOk text, sessionOk at 8% opacity fill, radius 20, padding 3/8, with a 6 px sessionOk dot before the text. Keep whatever logic decides the sync state (if there is an un-synced state, use the same pill in that state's colour).

2b. NEW SESSION BUTTON (replaces the "New session…" row; only when onNewSession != null, as now)
- A full-width button directly under the header (before the first divider): margin 2/4/6, height 36, radius 10, the same look as the main toolbar "Save ⌘↵ ›" primary button (dark teal gradient #22343F→#16222A, 1 px #4A7A96 border), centred bold plus icon (14 px, #9FC7DB) + "New session…" 13.5 px w700.
- Same action as the old row (widget.onNewSession); it closes the menu.
- If the header isn't shown (signed out), the button still sits at the top of the menu.

3. ROWS
- Every row 32 px high, radius 8, 8 px side padding, 13.5 px label, hover fill nocturneHv.
- Every row gets a leading Phosphor icon (regular, 16 px, nocturneT2), 10 px gap:
  Settings… = gearSix, Account & billing… = creditCard, Keyboard shortcuts = keyboard, Report a problem… = bug, Layout = layout, Admin mode = shieldCheck (fill + accentBright when on), Admin tools… = wrench, Switch account = arrowsLeftRight, Sign out = signOut.
- Shortcut hints (⌘, and ?) become small keycaps: 11 px w600 nocturneT3 on white 5% fill, radius 5, padding 2/6.
- Order: header, New session button, divider, [Settings…, Account & billing…, Keyboard shortcuts, Report a problem…] — [Layout] — [Admin mode + admin panel] (admins only) — [Switch account, Sign out / Sign in].

4. LAYOUT ROW (replaces the "Info Layout" / "Visual Layout" tick rows)
- One row: layout icon, "Layout", flexible space, a segmented switch [Info | Visual B].
- Segmented switch: dark well (#13171B), hairline border, radius 8, 2 px padding; each segment 24 px high, 12 px w600, radius 6; selected = accentSoft fill + accentEdge 1 px inner border, white text; unselected nocturneT2. The "B" sits as a tiny 10 px nocturneT3 hint inside the Visual segment.
- Info sets DesktopLayoutMode.captioning, Visual sets DesktopLayoutMode.bigPicture (same callbacks as now). Clicking a segment does not close the menu. B still toggles as before.


5. ADMIN MODE
- Row: shield icon, "Admin mode" in the normal text colour (NOT gold), switch on the right. The switch on = accent #4A7A96 track with a white knob; off = #2C343B track, grey knob. Remove FfTokens.gold from this row. Toggling stays open (closeOnActivate: false) as now.
- When adminOn, show an inset panel right under the row (margin 2/4/4, #13171B fill, hairline border, radius 10, 4 px padding) containing:
  - "Admin tools…" row (wrench, 30 px, 13 px).
  - PREVIEW row: 10.5 px w700 letter-spaced nocturneT3 label (58 px wide), then a segmented switch [Desktop | Mobile] with desktop / deviceMobile icons. Same behaviour as the current Desktop / Mobile ticks (onToggleMobileLayout only when it changes).
  - WINDOW row (macOS only, as now): segmented switch [1280 | 1400 | 1600]; selected = the current _windowSizeLabel; tapping calls _resizeWindow with the same values as _windowSizeOptions. Show just the width in the segments.
  - Segments in this panel do not close the menu.
- Remove the old indented tick rows for Desktop, Mobile and the three window sizes.

6. BOTTOM
- Switch account (arrowsLeftRight). Sign out in FfTokens.danger, icon also danger. Sign in (signed out) uses the signIn icon.

7. DONE WHEN
- The menu matches the mock in both states (admin off / admin on), with the New session button at the top, icons on every row, no gold, no tick-mark lists, and every action still works exactly as before.
