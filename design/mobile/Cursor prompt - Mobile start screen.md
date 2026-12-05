MOBILE start screen redesign (lib/screens/caption_v2/mobile/mobile_start_screen.dart). Match the "Redesign" and "First run" phones in ~/Downloads/Mobile Start Screen.html. Keep the existing callbacks (onNewCaptionSession, onRemoteControl, onIngest, settings). Desktop untouched.

Surfaces: background MobileDesign.panel (#181D22); cards on MobileDesign.chip (#1E242A). Padding 16 sides.

1. HEADER: "FloFile" (26px w700, letter-spacing −0.02em) with today's date under it ("Friday, December 4", 12.5px w500 textSecondary, from DateTime.now(), locale-formatted). Gear on the right in a 38×38 chip-filled square, radius 10, gear-six 19px textSecondary. Remove "What do you want to do?".

2. NEW CAPTION SESSION (primary): full width, 96px tall, radius 16, the primary gradient (#243848 → #15242E 60% → #0E181F) with a 1px inset accent ring and a soft teal glow (accent at ~22%, blur 24). Left: 52×52 icon box (radius 13, accent at 22% fill, 1px inset accentBright at 45%, images icon 26px #9FC3D8). Title "New caption session" 17px w700 white; subtitle "Pick a game, folder and start captioning" 12px #9FB4C2. Bold caret-right on the right. onTap → onNewCaptionSession.

3. INGEST + REMOTE: a 2-column row, gap 10, each 92px tall, radius 14, chip fill, 1px inset rgba(232,238,244,.08), padding 12. Top-left: a 34×34 icon box (panel fill, radius 9; trayArrowDown / bluetooth, 18px accentBright). Bottom: title 14px w600 text, subtitle 11px textSecondary.
   - Ingest: "Locked photos from a card" → onIngest.
   - Remote: when the Bluetooth remote can see the desktop, a 6px ok dot + "<desktop name> · nearby"; otherwise "Drive desktop FloFile". → onRemoteControl. Use whatever connection state bluetooth_remote_client already exposes; if none is cheap to read here, always show "Drive desktop FloFile".

4. RECENT GAMES: section label "RECENT GAMES" (the standard 10px uppercase tracked label) with an "All" text button on the right (12px w600 accentBright) → showMobilePastFoldersSheet.
   - Load with FloFileStorage.listGameFolders(), newest first, show up to 5 rows in one chip-filled card, radius 14, rows 58px with hairlines between.
   - Row: a 38×40 date block (panel fill, radius 9; month 8.5px w700 tracked textMuted over day 15px w700), then the matchup "CHA @ TOR" (14px w600) over a detail line (11px textSecondary: "<Sport> · <N> photos" if the sport and image count are cheap to get from the folder, otherwise just what's available), and a caret-right.
   - Today's game: the date block gets accent at 18% fill + 1px inset accentEdge, month in #9FC3D8, and a "TODAY" tag after the matchup (18px tall pill, accent 18% fill, #9FC3D8 10px w700).
   - Tap a row → open that folder directly into the captioning screen (same path the past-folders sheet uses when you pick a folder).
   - Parse date and teams from the folder name ("YYYY-MM-DD AWAY @ HOME").

5. FIRST RUN / no folders: replace the list with a dashed-border box (1px dashed rgba(232,238,244,.14), radius 14, padding 22 16): calendar-blank icon 26px textMuted, "No games yet" 13.5px w600, "Start a caption session and your games show up here to pick up later." 12px textSecondary. Hide "All".

Check: the screen opens with the date and the big teal New caption session; Ingest and Remote side by side; the last five games listed with today's highlighted; tapping a game reopens it in captioning; with no games, the empty hint shows.
