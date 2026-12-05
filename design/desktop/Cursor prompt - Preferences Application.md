DESKTOP Preferences → Application tab redesign (lib/widgets/preferences_dialog.dart). Match ~/Downloads/Desktop Preferences Application.html. Layout and presentation only: every setting keeps its existing preference key, default and behaviour. Don't change other tabs except where they share the new row / toggle widgets. Use FfTokens (nocturne*) colours and Phosphor icons.

1. PAGE
   - Content area fill nocturneEl (#181D22), padding 26 32 32, sections 26px apart.
   - Page heading "Application" (20px w700) with the line "How FloFile behaves while you caption, save and send." (12.5px textSecondary).
   - Sidebar unchanged in content; the selected item gets a 2px accent bar on its left edge and an accent-coloured icon.

2. ONE ROW WIDGET for every setting (make a shared _PrefRow):
   - Min height 60, padding 12 16. Left: 32×32 icon box (radius 8, fill nocturneEl, icon 16px textSecondary; accentBright when the setting is on). Then the name (13.5px w600) over a one-line description (12px textSecondary, 16px line height). Controls on the right.
   - Rows sit in cards: radius 12, fill nocturneSf (#1E242A), 1px inset rgba(232,238,244,.06), hairlines between rows rgba(232,238,244,.07).
   - Section label above each card: 10.5px w600, letter-spacing .13em, uppercase, textMuted.

3. ONE TOGGLE (shared _PrefToggle): 38×22, radius 11. On: accent fill, white 16px knob on the right. Off: nocturneHv fill, 1px inset rgba(232,238,244,.08), knob #B9C0C6 on the left. No white ring on the off state, and no separate "On"/"Off" text anywhere.

4. SECTIONS AND ORDER
   DEFAULTS
   - Default sport (select, 32px tall, input fill, min width 170): "Selected when you start a new session."
   - Save quality (select): "JPEG quality for edited photos (crop, straighten, grade). Caption-only saves keep the original file."
   - Resolution warning: a number field "3000 px" + toggle. "Warn when the longest side is under this many pixels." The toggle replaces "set 0 to disable" (keep treating 0 as off internally).
   WORKFLOW
   - FTP mode · File renaming (+ "Edit pattern" button) · Burst detection · Text recognition · Serial number bylines (+ "Edit list" button) · Firebar ("Type-to-caption bar (⌘K).").
   - Edit buttons: 30px, radius 8, hover fill, pencil icon; at 45% opacity and disabled while their mode is off.
   CAPTION FIELDS
   - Personality · Keywords ("Shown after Personality. Caption structure is edited under Caption.").
   BLUETOOTH REMOTE
   - Accept Bluetooth remote (toggle): "Let your phone drive this Mac's FloFile."
   - Below it, in the same card: "Pairing PIN" with "Enter this once on the phone; it reconnects automatically after that." and the PIN as four 38×46 digit boxes (22px w700, nocturneEl fill, 1px inset line2).
   - Footer row (top hairline): a status line on the left, then "New PIN" (secondary button) and "Pair phone" (primary gradient button, link icon).
   - Status line: map the advertising states to plain words with a coloured dot — ready/advertising → green "Ready to pair."; connected → green "<phone> connected."; the "Advertising has already started" error → gold "Already broadcasting. FloFile is visible to phones from an earlier start." with a "Restart" link that stops and restarts advertising; any other error → red "Bluetooth unavailable: <short reason>". Never show raw platform error strings.
   - Hide the PIN block and footer while "Accept Bluetooth remote" is off.
   INTEGRATIONS
   - Photoshop: path field ("Not set" placeholder, 280px) + "Browse…". "Used for “Open in Photoshop”."
   ADMIN (section label followed by the gold "Admin only" badge; only shown to admins, as now)
   - MLB inning timezone (select or field): "EXIF time is read as local time in this zone, then matched to MLB play-by-play."
   PRIVACY & SUPPORT
   - Send crash reports (toggle): "Anonymous crash details help fix bugs faster."
   - Report a problem: "Send logs and a note to support." with a "Report…" button (opens the existing report flow).

Check: every setting from the old tab is present and still works; all toggles look the same; Edit buttons dim when their mode is off; the Bluetooth card never shows a raw error; Admin only settings stay hidden for non-admins.
