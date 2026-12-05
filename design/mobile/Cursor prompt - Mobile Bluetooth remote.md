MOBILE Bluetooth remote screen redesign (lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart, the connected state). Match the "Controls at the bottom" phone in ~/Downloads/Mobile Bluetooth Remote Bottom Controls.html (both teams, all non-player buttons at the bottom): BOTH rosters and the actions on ONE screen, no tabs. Fall back to the "One team at a time" phone (same file) only when the rosters are too big to fit. Reuse the mobile captioning screen's widgets wherever possible (period row, segmented tabs, roster tile + fit rule, football rail, dock / primary button), so the remote looks and feels the same as captioning on the phone. Pairing / scanning / PIN screens unchanged. Desktop unchanged except the two small protocol additions in step 7.

Surfaces: screen background MobileDesign.panel (#181D22); tracks / tiles / buttons on chip (#1E242A), the same as the phone captioning screen.

1. HEADER (48px)
   - Back caret (36×36, textSecondary).
   - Title "Remote" (15px w700) over the status: a 7px ok dot (with a soft ring) + the host name from RemoteSessionState.hostName (11px textSecondary). If disconnected or reconnecting: gold dot + "Reconnecting…", or danger dot + "Disconnected".
   - Right: a frame counter chip "1 / 82" (30px tall, chip fill, current index text w600, total textSecondary) from frameIndex / frameCount, then a ⋯ button (34×34) opening a menu with "Disconnect" and "Forget this Mac". Remove the red "Disconnect" text from the header.

2. NO CAPTION ON THE PHONE: don't show the caption text (captionPreview) on the remote at all; the caption is read on the desktop. The selected player tile (teal ring) and the selected verb (orange) show what is set. If state updates stop arriving for >5 s, the header status dot turns textMuted and the status reads "Waiting for desktop…".

3. PERIOD ROW: the shared mobile period row, buttons from inning / maxInning / periodLabel. Tap → setInning(i). It is NOT under the header any more: it sits at the bottom, between the verbs and the dock (see 4).

4. BOTH-TEAMS BODY (default; padding 4 12 0, no scrolling):
   - HOME roster under a heading row: "<HOME ABBR>" (11px w700, letter-spacing .08em) + "HOME" (10px w600 tracked textMuted) + a hairline filling the row (6px above, 5px below).
   - Order top to bottom: header → HOME roster → AWAY roster → (flex gap) → CONTROLS BLOCK → dock. The rosters sit at the top; any spare height goes between the rosters and the controls block.
   - Roster grid: 8 columns, gap 4, tiles 50px tall (number 19px), radius 7; surname 6.8px w600 uppercase (ellipsis) over the number 18px w700 with the shared jersey glow. No "Name #3" text. Selected players (selectedCodes): accentSoft fill + accent ring. Tap → selectPlayer(code).
   - AWAY roster: same heading ("<AWAY ABBR>" + "AWAY") and same grid.
   - CONTROLS BLOCK (padding 0 12 2, 1px top border rgba(232,238,244,.06), background rgba(0,0,0,.08)): the "ACTIONS" heading (same style, textMuted) and the VERBS: 4 columns, gap 4, buttons 38px tall, radius 8, chip fill, 11.5px w600, centred, up to 2 lines. Selected verb (selectedVerb): accentSoft fill + accent ring, label in warm. Tap → selectVerb(key).
   - Then the PERIOD ROW (padding 8 0 4) as the last row of the controls block, directly above the dock. So actions → period → Prev / Clear / Save / Next are all in the thumb zone.
   - If only the verb list is too long, the verb grid scrolls on its own; rosters never scroll.
   - No "Also" row on the remote (no protocol command for it).

5. FALLBACK: ONE TEAM AT A TIME (automatic)
   - Measure: if both rosters at 8 columns would need tiles under 40px tall to fit with the actions (e.g. baseball 26 + 26 with a long verb list), or the sport is football, switch to this layout instead.
   - A two-segment team switch "<HOME> | <AWAY>" (shared segmented style) + the settings button under the period row; then the selected team's roster at 6 columns, 58px tiles (surname 8.5px, number 20px); then the "ACTIONS" heading and verbs at 4 columns, 48px, then the period row above the dock (same bottom grouping). Football uses the shared OFF / DEF / ST rail on the roster.
   - After Save ›, keep the same team selected.

6. DOCK (bottom, 1px line top border, padding 8 12 0, gap 6, SafeArea bottom), all 48px tall, radius 12:
   - ‹ (52 wide, chip fill) → prevFrame()
   - "Clear" (72 wide, chip fill, textSecondary) → clearCaption()
   - "Save ›" (Expanded, the primary gradient button, 16px w600 white) → save() then nextFrame() (do both from the phone; no new command needed)
   - › (52 wide, chip fill) → nextFrame() without saving
   - A light haptic (HapticFeedback.selectionClick) on every player, verb, period and dock tap.

7. PROTOCOL ADDITIONS (small, backwards compatible): add optional "homeAbbr", "awayAbbr" and "sport" to the desktop's state message (RemoteSessionState in remote_protocol.dart, filled by bluetooth_remote_host.dart from the open session). Fall back to "Home" / "Away" and no football rail when they're missing.

Check: connect to the desktop; header shows "Remote · <Mac name>" and 1 / N; both teams and the verbs are visible at once for hockey / basketball rosters (football falls back to the team switch); there is no caption text on the phone; picking a player highlights it and the caption updates on the desktop; picking a verb turns it orange; Save › saves and moves to the next frame on the desktop; ‹ / › move without saving; the period row changes the desktop period; Disconnect is in the ⋯ menu.
