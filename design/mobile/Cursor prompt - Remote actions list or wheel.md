Rebuild the phone Bluetooth remote layout. Mock: design/mobile/screens/Remote actions list or wheel.html (open it in a browser). The actions can be shown two ways, LIST (word list) or WHEEL, switched by a small toggle right in the Actions heading. Everything must fit on one screen with no scrolling on a normal iPhone (390×844); only the roster page may scroll if a roster is too big (football).

FILES
- lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart — the remote UI.
- lib/services/bluetooth_remote/remote_protocol.dart — protocol additions below.
- lib/services/bluetooth_remote/bluetooth_remote_host.dart — handle the new commands, send the new state field.
- lib/screens/caption_v2/caption_v2_screen.dart — wire copy / paste / paste last into the host (see 4).
Use the Nocturne mobile palette (MobileDesign). Keep every existing behaviour (connection, hello, period / half / quarter modes, pre/post, frame counter, settings menu).

1. LAYOUT (top to bottom)
   a. Header as now: back, "Remote", connected device with green dot, "1 / 82" pill, ··· menu.
   b. TEAM SWITCH: one segmented control, two halves "<HOME ABBR> Home" | "<AWAY ABBR> Away" (13px w700 abbr + 11px w600 label), 30px tall, panel background, selected half = accentSoft fill + 1px accent ring (slides between halves). On the half that is NOT showing: a small accentBright count badge with how many players are selected on that team (hide when 0), and a small gold filled push-pin icon if the pinned player is on that team.
   c. ROSTER PAGER: a horizontal PageView with two pages (home, away). Swipe left/right OR tap the switch to change; the switch and two page dots under the roster stay in sync. The next page peeks a few px at the right edge. Each page: 7 columns, gap 4, tiles 42px tall, radius 8, chip fill. Tile = surname (6.6px w600 uppercase, textSecondary, ellipsis) over the jersey number (18px w700 with the shared jersey glow). Selected (selectedCodes): accentSoft fill + 1.5px accent ring. Tap → selectPlayer(code). Long-press → toggle pin (see 3). Remember the page per session; after Save › stay on the current page.
   d. ACTIONS — heading row: label "ACTIONS" (10px w600 tracked textTertiary) + hairline + on the right a two-segment toggle "List | Wheel" (22px tall, 10.5px w600, icons list-dashes / circle-half-tilt 12px, selected = accentSoft fill + 1px accent ring, panel background, 1px faint ring). Tap flips the view instantly. Save the choice on the phone (SharedPreferences) and restore it next launch; default List. Both views share selectedVerb / pinnedVerb.
      LIST VIEW (word list, no boxes):
      - All verbs, sorted A–Z (case-insensitive), laid out as one flowing Wrap like a paragraph: each verb is a tappable word (13px w500, text colour, padding 5×3, radius 7) and words are separated by a small "·" in textTertiary.
      - Letter index: before the FIRST verb of each starting letter, a small badge with that letter (9px w800, #0E181F on accentBright, radius 3, padding 2×3). Keep the badge and its word together (never wrap between them).
      - Selected verb (selectedVerb): accentSoft fill + 1.5px accent ring, text in warm (#E8763A). Tap → selectVerb(key). Long-press → toggle pin (verbPin, already in the protocol).
      - Pinned verb (pinnedVerb): 1.5px gold ring rgba(232,197,71,.8) + a tiny gold filled push-pin at the top-right corner. If it's also selected, keep the warm text and use the gold ring.
      - Must fit all hockey verbs (36) without scrolling; if a sport has more than fit, shrink the font to 12px before anything scrolls.
      WHEEL VIEW:
      - Row: a vertical wheel (ListWheelScrollView, flexible width, ~244px tall, panel background, radius 14, top/bottom fade) + a 20px A–Z strip on the right.
      - Wheel items: all verbs A–Z. Centre item 21px w600 in warm inside a 44px "band" (accentSoft 35% fill + 1.5px accent ring, inset 10px); items shrink and fade with distance (16 / 14.5 / 13 / 12px, opacity .85 / .7 / .5 / .35). Light haptic tick per item.
      - Whatever settles in the band becomes the selected verb: send selectVerb(key) when the wheel stops (not on every tick). When selectedVerb changes from the Mac, animate the wheel to it.
      - Pinned verb shows a gold filled push-pin after its label. Long-press the band → toggle pin (verbPin).
      - A–Z strip: only letters that start a verb; tap or drag over it to jump the wheel to the first verb of that letter; the letter of the centred item is highlighted (#0E181F on accentBright, radius 4).
      - Under the wheel: "RECENT" label (9px w700 tracked textTertiary) + up to 4 chips (28px, radius 14, chip fill, 11.5px w600) with the last 4 different verbs used on this phone this session; tap → select it (wheel animates there).
   e. PERIOD row as now (shared style).
   f. CAPTION TOOLS row (new): four equal buttons, 34px tall, radius 9, panel fill with a faint 1px ring: [copy icon] Copy · [clipboard-text icon] Paste · [arrow-bend-down-left icon] Paste last · [eraser icon] Clear. Icons 14px in accentBright (Clear's icon in textSecondary), labels 11.5px w600 textSecondary. Clear moves here from the dock.
   g. DOCK: ‹ (58px) | Save › (primary gradient, fills the rest) | › (58px). Same actions as now.

2. PLAYER PINS
   - Pinned player tile: gold ring rgba(232,197,71,.75) + tiny gold push-pin top-right; shorten the surname a little so the pin doesn't cover it.
   - State: add `pinnedPlayerCode` (String?) to RemoteSessionState (toJson/fromJson/copyWith), filled by the host from controller.pinnedPlayer (same h/v code format as RemotePlayerInfo.code).

3. PROTOCOL ADDITIONS (RemoteCommandOp + host)
   - `playerPin` (code): find the player by code and call controller.togglePlayerPin(player, isHome: …), then noteRemoteCaptionChange(), same pattern as verbPin.
   - `copy`, `paste`, `pasteLast`: no payload. See 4.
   - Bump/handle versions so an older phone or Mac ignores unknown ops/fields gracefully (no crash, ack ok:false 'Unsupported').

4. COPY / PASTE / PASTE LAST ON THE MAC
   These live in the screen today (_copySelection, _pasteSelection, _pastePreviousSelection in caption_v2_screen.dart). In _syncBluetoothRemoteHost, give the host three callbacks that call exactly those methods, so the remote does the same thing as the Mac's toolbar buttons (same clipboard payload, same apply, same timing prompt on the Mac if one appears). Ack ok after the call completes; ack ok:false with the reason if paste had nothing to apply.

5. FOOTBALL / BIG ROSTERS
   If a roster needs more than 4 rows at 7 columns, that roster page scrolls vertically inside its own area (or uses the existing OFF / DEF / ST rail); the actions, period, tools and dock never move.

CHECK
- iPhone 390×844, List view: header, team switch, a 25-player roster, all 36 hockey actions, period, tools row and dock are all visible with no scrolling and nothing clipped. Wheel view: wheel, A–Z strip and Recent row all visible too.
- The List / Wheel toggle flips instantly, keeps the selection and pin, and is remembered after relaunch.
- Swipe and the team switch stay in sync; the other team's badge and pin show correctly.
- Tap / long-press on players and actions select / pin as described; pins match the Mac (pin on the phone shows on the Mac and vice versa).
- Copy, Paste, Paste last and Clear on the phone do exactly what the Mac toolbar buttons do.
- An older Mac or phone build doesn't crash on the new ops/fields.
- flutter analyze passes with no new warnings.
