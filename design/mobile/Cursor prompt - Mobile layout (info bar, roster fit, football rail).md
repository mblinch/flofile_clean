MOBILE captioning screen only (lib/screens/caption_v2/mobile/mobile_caption_workspace.dart). Desktop untouched. No caption / save / IPTC / FTP logic changes.

Mocks in ~/Downloads — open each and match layout and styles:
- Mobile Photo Info Bar.html: the thin info bar under the photo
- Mobile Roster Fit.html: the order, the filmstrip pinned above the dock, the roster that always fits, and the caption "… more"
- Mobile Football Unit Rail.html (the "Try" phone): the OFF / DEF / ST rail for football

Use MobileDesign constants (mobile_design.dart). Phosphor icons.

1. ORDER, top to bottom
   header → photo window → INFO BAR → personality line + caption → period row → TOR / Actions / CHA tabs → ROSTER (fills the remaining height, no scroll) → Also row → FILMSTRIP (pinned) → dock bar.

2. INFO BAR (replaces the row under the photo with filename / time / IPTC / Edit buttons)
   - Directly under the photo window, full width, 24px tall, fill #0B0E10 (same as the photo window), 1px top line rgba(232,238,244,.06). Padding 0 6 0 12, gap 8.
   - Left: filename (10.5px w500 textMuted, letter-spacing .02em, ellipsis, truncates first) · a 2px textMuted dot · PhosphorIconsRegular.clock 11px textMuted + shot time (10.5px w500 textSecondary).
   - Right: two text buttons with no fill or border: "IPTC" (tag icon) and "Edit" (crop icon), 11px w600 accentBright, 12px icons, padding 0 7, full 24px tap height, a 1×11 line2 divider between them. Same onTap handlers as the current IPTC / Edit buttons.
   - The photo keeps only the frame counter tag, bottom-left. Nothing else on the picture.
   - The personality line is plain text (no links).

3. FILMSTRIP pinned above the dock
   - Move the filmstrip (thumbs + All button) out of the top area. It sits directly above the dock bar, part of the fixed bottom area, and never scrolls or moves.
   - Row padding 6 top/bottom, 12 sides, 1px `line` hairline on top, background bg. Thumbs, status dots, All button and behaviour unchanged.

4. ROSTER ALWAYS FITS (MobilePlayerPane): no scrolling
   - LayoutBuilder on the space between the tabs and the Also row. rows = ceil(players / cols); tileHeight = (availableHeight − 5*(rows−1)) / rows.
   - Start at 5 columns; if tileHeight < 36, use 6. Tiles never go below 36px; if 6 columns still can't reach 36, apply step 5, then re-measure.
   - Tile number 17px w700 when tileHeight ≥ 44, else 15px; surname 8–8.5px w600 uppercase, ellipsis. Other tile styles unchanged.
   - The Actions (verbs) tab follows the same fit rule only if it would overflow.

5. MAKE ROOM WHEN NEEDED (in this order, only until roster tiles reach 36px)
   a. Caption folds: clamp at 4 lines with a "… more" text button (11px w600 accentBright) under it; tap expands in place, tap again collapses. Never cut into the user part (player + verb + opponent + period): if the user part alone is longer than 4 lines, show all of it and fold only the template text after it.
   b. Clamp at 3 lines instead of 4.
   c. Hide the personality line (the names are already in the caption).

6. FOOTBALL (NFL / NCAAFB): one unit at a time, with a left rail
   - Rosters this big show one unit at a time. Unit from Player.position: OFF = QB RB FB HB WR TE OT OG OL T G C; DEF = DE DT NT DL EDGE LB ILB OLB MLB CB S SS FS DB; ST = K P LS KR PR. Unknown or missing → OFF.
   - RAIL on the left of the roster grid, inside the roster area: 38px wide, the full height of the roster area, 6px gap to the grid. Three equal-height buttons stacked with 5px gaps: "OFF", "DEF", "ST" (10px w700, letter-spacing .06em, textSecondary), each with its player count under it (9px w600, textMuted). Radius 8, panel fill, 1px inset line. Selected: accentSoft fill, 1px inset accent ring, label in text, count in #9FC3D8.
   - The grid takes the remaining width and keeps the fit rule from step 4.
   - Unit choice is remembered per team (home and away separately) for the session.
   - The Also row stays normal: "ALSO" · HC <coach> · Players · Team · Teams.
   - If most of the roster has no position data, don't split; use the fit rule with up to 7 columns.
   - Other sports: no rail, full-width grid.

7. Header, counter on the photo, dock bar: unchanged.

Check when done:
- Basketball (17): 5 columns, no scroll, tiles ≥ 36px.
- Hockey (26): 6 columns, no scroll; caption folds to "… more" if needed, and tapping it shows the whole caption.
- NFL (53): OFF / DEF / ST rail on the left; each unit fits with no scroll; switching teams remembers each team's unit.
- Swipe between short and long captions: the filmstrip and dock never move.
- Info bar: filename truncates before the time; IPTC and Edit open the same screens as before.
