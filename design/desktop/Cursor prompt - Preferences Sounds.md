Redesign the Sounds page of Preferences to match the Application and Account pages. Mock: ~/Downloads/Desktop Preferences Sounds.html (preview: "Desktop Preferences Sounds preview.jpg"). Code: lib/widgets/preferences_dialog.dart (MASTER / CHIMES block, around lines 680–840). Keep all existing logic: the same prefs (master, ftpCompleteSoundEnabled, ftpCompleteSoundPath, burstDetectionSoundEnabled), FtpCompleteSound.play(preview: true), BurstDetectionSound preview, NativeFilePicker with the same audio types. This is layout and styling only.

0. REUSE the shared parts from the Application / Account pages: page header, section label, card, _PrefRow (32px icon tile, name, one-line description, controls right, 60px min height, hairlines between rows), _PrefToggle, button styles. Same page padding and section gap.

1. HEADER: "Sounds" / "Chimes for things that happen while you're looking at the photo."

2. ALL SOUNDS (section label "All sounds", one card, one row):
   - Icon speaker-high (on) / speaker-slash (off). Name "Play sounds".
   - Description: on → "Turn off to mute every chime below." off → "All chimes are muted. Your choices below are kept."
   - Right: toggle (the master pref).
   - When off, the whole Chimes section is drawn at 45% opacity, but stays clickable (changing a chime still saves; preview still plays so you can test).

3. CHIMES (one card, one row per chime, no second line of buttons):
   - FTP complete: icon cloud-check, "FTP complete", "When a batch finishes sending."
   - Burst detection: icon stack, "Burst detection", "When you land on a multi-frame burst."
   - Controls on the right of each row, gap 10:
     a. Preview: round 30px button (nocturneHv fill, filled play icon 13px). While playing: accentSoft fill + 1px accent ring.
     b. Sound: 30px tall, min 200px wide, radius 8.
        • FTP complete = a PICKER (nocturneInput fill): icon (bell-simple for built-in, file-audio for custom) + sound name (12.5px w500; custom = the file name only, not the path) + "Custom" in textTertiary 11.5px when custom + caret-down. Tooltip on hover = the full path.
          Click → menu (radius 10, #20262C, 1px rgba(232,238,244,.1) ring, shadow, 5px padding, 32px items): "Built-in chime", the custom file name (if one is set, tick on the one in use), divider, "Choose file…". Choosing an item saves it and plays it once (same as today). "Built-in chime" = saveFtpCompleteSoundPath(null). If the saved custom file no longer exists, show its name in danger colour with "Missing" instead of "Custom", and play the built-in.
        • Burst detection has no custom sound, so show a plain LABEL (transparent, 1px inset rgba(232,238,244,.08), textSecondary): bell icon + "Built-in beep". No caret, not clickable.
     c. The toggle for that chime.
   - Remove the old Play / Choose / Built-in buttons and the path text under them.

4. CHECK
   - Master off dims the chimes and mutes playback in the app (except previews); master on restores, with each chime keeping its own on/off.
   - Choosing a file, switching back to Built-in, and a deleted custom file all show correctly.
   - The page lines up with Application and Account: same header, labels, cards, row heights, toggle.
   - flutter analyze passes with no new warnings.
