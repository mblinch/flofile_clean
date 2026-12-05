Redesign the FTP page of Preferences (lib/widgets/ftp_settings_panel.dart) to match the Application / Account / Sounds pages, and make it fit WITHOUT SCROLLING at the normal Preferences size. Mock: ~/Downloads/Desktop Preferences FTP.html (preview: "Desktop Preferences FTP preview.jpg"). Keep all existing logic: profile load/save/duplicate/delete, unsaved-changes dialog, test connection + lastTestOk, rename template service (ftp_rename_template.dart) incl. the {date}/{time} format menus, initials + Cameras button, copy-to Browse. Layout and styling only, except where noted.

0. REUSE the shared parts from the other pages: page header, section labels, card, input style (32px, radius 8, nocturneInput), buttons, toggle, primary gradient button. Page padding 22 28 24, gap 16.

1. HEADER ROW: left = "FTP profiles" / "Where your photos go when you send." Right, bottom-aligned with the description: lock icon + "Saved on this Mac only. Never synced to your account." (11.5px textTertiary). Remove the big privacy banner (keep its full wording in the unsaved-changes dialog as now).

2. ONE PANE (card, fills the remaining height, no scroll): profile list on the left (200px, 1px right hairline), editor on the right.

3. PROFILE LIST: "PROFILES" label, then 34px rows: 7px dot (ok green = lastTestOk true, danger = false, textTertiary = never tested) + name 13px w600 + "DEFAULT" (9px w700 gold) on the default profile. Selected: nocturnePanel fill + 2px accent left edge, text colour. Then "+ New profile" in accentBright. At the bottom of the list (top hairline): a tiny legend: "Last test connected / Last test failed / Not tested" with the three dots.

4. EDITOR (padding 16 20 14, gap 14):
   a. Title row: profile name 17px w700 with a small pencil (click to edit inline; it's the Profile name field), then right-aligned text buttons: "Make default" (star; only if the app supports a default profile — it shows DEFAULT already, so wire it to whatever sets that), "Duplicate", "Delete" (danger colour).
   b. "CONNECTION" group label with a hairline to the right, then two field rows (labels 11px w600 textSecondary above, red * for required, "Optional" right-aligned in textTertiary):
      Row 1: Host (flex) | Port (84px) | Passive mode (170px, outlined box with the label and the toggle inside, aligned with the inputs).
      Row 2: Username | Password (with an eye toggle to show/hide) | Remote path, Optional, placeholder "/" — three equal columns.
   c. "AFTER UPLOAD" group label, then:
      Row 1: Copy file to (Optional; folder icon + path) | Browse… (32px).
      Row 2: Rename uploaded file (flex; right hint "Needs {n} and {initials}"; monospace pattern with tokens drawn in #9FC3D8) | Sequence digits (120px dropdown, "4 digits"; same options the current Digits button gives) | Your initials (110px; keep the "Cameras" button when serial bylines are on — put it as a small link in that field's label row).
      Row 3: "Insert" + one wrapping row of 24px chips (monospace 11.5px): {n}, {initials}, {date}, {time}, {away}, {home}, {original}, {photographer}. Click inserts the token at the cursor. Chips already in the pattern: accentSoft fill + accentEdge ring. {n} and {initials} carry a small gold "req". {date} shows its current format (e.g. "YYYYMMDD") and a caret that opens the existing date-format menu; {time} likewise. These replace the eight full-width variable bars and the big "Sequence {n}" card.
      Row 4: preview: "Next file" + the example file name in monospace + "· sequence at 0001" in textTertiary. If {n} or {initials} is missing, show the existing "Required · add {n} to the pattern" message here in danger colour instead.
   d. Move the "Used for {initials}. Leave blank to use…" help text into a tooltip on the Your initials label.

5. FOOTER (56px, top hairline): left = status: dot + bold result + detail, e.g. "Connected · tested today 4:52 PM" (ok), "Didn't connect · <reason>" (danger), "Not tested yet" (textTertiary), "Connecting…" while testing. Store the last test time with lastTestOk if it isn't stored already. Right = "Test" (secondary, plugs icon) and "Save" (primary). Keep Cancel only if it's needed for the new-profile flow.

6. CHECK
   - At the default Preferences window size, the full editor (header to footer) is visible with no scrollbar. If the window is made smaller than that, the editor body (not the whole page) scrolls.
   - Insert chips work at the cursor; required-token warning shows; date/time format menus still work.
   - New profile, duplicate, delete, unsaved-changes prompt and Test all behave as before.
   - Page lines up visually with Application, Account and Sounds.
   - flutter analyze passes with no new warnings.
