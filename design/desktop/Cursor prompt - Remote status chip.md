Polish the "Remote mode - ready - Phone" status in the desktop title bar. Reference: design/desktop/Remote status chip.html (open it in a browser and match it). Look only: the BluetoothRemoteHost logic, _ensureLookingForPhone, the tap action, the tooltips and the desktop-only check stay exactly as they are.

File: lib/screens/caption_v2/caption_v2_screen.dart, the remote status widget whose build() makes the label 'Remote mode - ready - $phoneLabel' / 'Remote mode - ready' / 'Remote mode - Not connected' (currently a _TitleHoverChip, height 22).

1. SHAPE
- One pill, height 28 (same as the New session button), radius 14, padding left 9 / right 11, fill nocturneEl (chip colour), 1 px nocturneLn border, keep the existing hover behaviour.
- Contents in a row, 8 px gaps:
  a) Phosphor deviceMobile icon, 15 px, with a 7 px status dot at its bottom-right corner (dot has a 1.5 px ring in the pill colour so it reads as a badge).
  b) "Remote", 12 px w600 nocturneT2.
  c) A 1 × 12 px hairline divider (nocturneLn).
  d) The state text, 12 px (see below).
- Drop the Bluetooth icon and the separate green dot in front.

2. STATES (same conditions as now)
- connected: state text = phoneLabel (the device name, or "Phone" as now), w650 nocturneTx. Dot = sessionOk green. Icon colour #CFE7F3. The pill gets a faint teal look: gradient #1B2A33 → #152027 and a 1 px accentEdge (#3A6076) border.
- ready but not connected (listening): state text = "Waiting for phone", w600 #8EC8E6. Icon and dot accentBright #5A8EAB, the dot slowly pulses (1.6 s ease-in-out loop on opacity 1 → 0.55, use an AnimationController or a repeating AnimatedOpacity; stop the animation when the state changes).
- not ready: state text = "Off" w600 nocturneT2, then "Turn on" w650 #8EC8E6 (2 px left gap). Dot grey #5A636B, icon nocturneT2.
- _busy: replace the icon with a 12 px circular spinner (1.5 px stroke, accentBright arc on #3A434B), state text "Starting…" nocturneT3. Remote text stays nocturneT2.

3. KEEP
- Tooltips: "$phoneLabel is connected" / "Looking for your phone…" / "Tap to start remote mode".
- Tap: if (!_busy) _ensureLookingForPhone(), as now.
- Spacing to the settings gear on the right as now; the pill's vertical centre matches the New session button.

4. DONE WHEN
- The title bar shows one tidy pill in all four states like the mock, with no dashes and no repeated "ready", and remote mode behaves exactly as before.
