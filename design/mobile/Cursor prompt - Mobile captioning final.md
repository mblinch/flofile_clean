MOBILE captioning screen — final layout (lib/screens/caption_v2/mobile/mobile_caption_workspace.dart). Match ~/Downloads/FloFile Mobile Captioning - Final.html: open it and match layout and styles exactly. It shows three states: caption in progress, a fresh photo, and football. Phone only; desktop untouched. No caption-building, save, IPTC-writing or FTP logic changes beyond what is listed. Use MobileDesign constants (mobile_design.dart) and Phosphor icons. Some of this is already built; check each item and change only what doesn't match.

ORDER, top to bottom
header → photo window → info bar → personality + caption → period row → tabs → roster (fills the space, no scroll) → Also row → filmstrip → dock bar (SafeArea bottom on the dock).

1. HEADER (MobileCaptionHeader)
   - No matchup / date text. Row: Ingest pill · FTP status pill (Expanded) · Share · gear. Padding 0 6 0 12, gap 6.
   - INGEST PILL, idle: 28px tall, radius 8, padding 8 left / 10 right, fill panel (same as the FTP pill), NO border, no accentSoft tint. trayArrowDown 15px accentBright + "Ingest" 12px w600 text. Busy ("Scan…" / "4 / 12" with progress fill) and "N new" (newWord tint) states unchanged.
   - FTP STATUS PILL: unchanged (idle "PhotoShelter · N sent", sending, just sent, failed, stopped; tap → FTP sheet / history).

2. PHOTO WINDOW
   - Only the frame counter tag sits on the picture: bottom-left, anchored to the photo's own corner (not the letterbox). Tap → grid.

3. INFO BAR (_PhotoInfoBar)
   - 36px tall, fill #0B0E10, 1px top line rgba(232,238,244,.06), padding 0 6 0 12, gap 8.
   - Left: filename (11px w500 textMuted, Flexible loose, ellipsis, truncates first) · 2px textMuted dot · clock 11px textMuted + shot time (11px w500 textSecondary). Then Spacer.
   - Right: JOINED CAPSULE: 28px tall, radius 8, fill panel, no border, ClipRRect. Two halves, each its own tap with the existing onTap: "IPTC" (tag) and "Edit" (crop); icons 14px accentBright, labels 12px w600 text, padding 0 11, gap 5; a 1px line2 divider between them; the pressed half's fill goes to hover.

4. PERSONALITY + CAPTION
   - Personality line as plain text. Caption: user part in text, verb in warm, template in textSecondary.
   - EMPTY STATE (no player yet): instead of "Tap a player to start the caption.", render the caption template greyed out (textMuted, 12/15) with a placeholder chip "Player" where the user part goes (16px tall, radius 4, accentSoft fill, 1px inset accentEdge, #9FC3D8, 11px w600). If the template can't render yet, fall back to the old line in textMuted.

5. PERIOD ROW and TABS: unchanged (label "QTR" is fine for football if the sport config already does that).

6. ROSTER ALWAYS FITS (MobilePlayerPane / _fitGrid)
   - rows = ceil(players / cols); tileH = (available − 5*(rows−1)) / rows.
   - Start at 5 columns; use 6 if tileH < 36. Clamp tileH to [36, 64]: change the cap from MobileDesign.playerH (50) to a new MobileDesign.playerHMax = 64.
   - Number 20px when tileH ≥ 56, 17px when ≥ 44, else 15px; surname 9px when tileH ≥ 56, otherwise as now.
   - Make room only if tiles would go under 36, in order: (a) fold the caption to 4 lines with a "… more" text button (11px w600 accentBright), never cutting into the user part; (b) fold to 3 lines; (c) hide the personality line.
   - The Also row sits directly under the grid (6px gap). Any space left over goes below the Also row, never between the grid and the chips.

7. NUMBER GLOW (same as desktop)
   - Add a shared helper, e.g. FfTokens.jerseyGlow({required Color color, bool selected = false, bool favourite = false}), returning:
     [Shadow(color: favourite ? Color(0x8CE8C547) : color.withValues(alpha: 0.35), blurRadius: favourite ? 8 : (selected ? 10 : 6))]
   - Use it on the jersey NUMBER only (not the surname) on mobile tiles, and switch desktop_drum_picker.dart's jersey Text (around line 3864) to the same helper.
   - Favourite tile number shows in gold with the gold glow.

8. FOOTBALL (NFL / NCAAFB)
   - One unit at a time. Unit from Player.position: OFF = QB RB FB HB WR TE OT OG OL T G C; DEF = DE DT NT DL EDGE LB ILB OLB MLB CB S SS FS DB; ST = K P LS KR PR. Unknown → OFF. If most players have no position, don't split (fit rule with up to 7 columns).
   - RAIL left of the grid inside the roster area: 38px wide, matching the grid's height, 6px gap. Three equal buttons stacked with 5px gaps: "OFF" / "DEF" / "ST" (10px w700, letter-spacing .06em, textSecondary) with the count under each (9px w600 textMuted). Radius 8, panel fill, 1px inset line. Selected: accentSoft fill, 1px inset accent, label text, count #9FC3D8.
   - The unit is remembered per team (home and away) for the session. The Also row stays normal (ALSO · HC · Players · Team · Teams).

9. FILMSTRIP + DOCK
   - The filmstrip sits ABOVE the dock bar: padding 6 12, 1px line top border, background bg. Thumbs, dots and All button unchanged.
   - The dock bar is last. Its FTP button label is just "FTP" ("FTP N" when more than one photo is selected); don't use the "FTP: <profile>" label on mobile.

Check when done:
- Basketball 17: tiles fill down to the Also row with no dead gap and no scroll; numbers glow softly, the selected tile a bit more, a favourite in gold.
- A fresh photo shows the greyed template with the Player chip.
- The info bar reads "_MDB9994 · 🕒 3:10:56 PM" on the left with the IPTC | Edit capsule on the right.
- The Ingest pill looks like the FTP pill (same fill, no border).
- NFL: the OFF / DEF / ST rail is on the left and each unit fits with no scroll.
- The filmstrip sits above Save / FTP; the dock button says FTP.
