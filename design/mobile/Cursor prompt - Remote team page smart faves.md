Team page (TOR / FLA) layout plus smart faves on the remote. Files:
- lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart (UI, used by the phone remote and Big Picture)
- lib/screens/caption_v2/data/caption_v2_controller.dart (quick-verb lists)
- lib/services/bluetooth_remote/remote_protocol.dart, bluetooth_remote_host.dart, bluetooth_remote_client.dart, local_remote_facade.dart (syncing the lists)
- the quick-verb picker in lib/screens/caption_v2/layout/verb_index_panel.dart (_QuickVerbPickerDialog)

References (open them in a browser):
- design/mobile/screens/Remote team faves.html, option A: the layout.
- design/mobile/screens/Remote smart faves.html, ideas 1, 2 and 3: the behaviour.

Apply design/mobile/Cursor prompt - Remote verbs page.md first if it hasn't been done. This prompt assumes the VERBS page no longer shows a faves strip.

PART 1 — TEAM PAGE LAYOUT (look only)
1. Remove the jersey-range labels/dividers ("3–24", "26–43", …) from the player grid. The grid stays sorted by number, 6 columns, 5 px gaps.
2. The player tiles stretch to fill the space between the tab bar (and the pin row, if shown) and the faves strip: equal row heights, min 46 px. Keep the existing tile look, the G goalie tag, selected = teal, and pinned = teal badge.
3. Below the grid, add the faves strip (see Part 2), then the ALSO row (unchanged). Order: tabs → [pin row] → player grid → faves strip → ALSO.
4. Faves strip look:
   - Background rgba(90,142,171,.06), 1 px top border rgba(255,255,255,.07), padding 5 8 7.
   - Header line, centred: an icon (filled star, or the goalie icon for the goalie list) plus a label in 9.5 px w700, letter-spacing .12em, #7FB4CF ("IN-GAME", "PRE-GAME", "POST-GAME", "GOALIE"). Then an optional "· 1st period" or "· Stolarz" in #6A6E73.
   - Words, centred Wrap: 13 px w500 #DDE3E8, padding 2.5×5, radius 6, with a "·" separator attached to the end of each word (never at the start of a line).
   - Never truncate a verb. Selected verb = teal fill + accentBright border. Pinned verb = #3A6076 outline.
   - Tapping a word selects that verb (the same as tapping it on the VERBS page).

PART 2 — SMART FAVES (behaviour)
A. FOUR LISTS INSTEAD OF ONE
- Replace the single quickVerbKeys list with four lists, per sport, each up to quickVerbLimit (12):
  - pre: Pre period
  - game: periods 1/2/3/OT, and innings/halves/quarters for other sports
  - post: Post
  - goalie: goalie verbs
- Store them in PreferencesService the same way getQuickVerbs/saveQuickVerbs work now (per sport).
- Migration: the existing quickVerbKeys list becomes `game`. The others start empty.
- Keep quickVerbKeys working as a getter for the list currently shown (see B), so older call sites still behave.

B. WHICH LIST THE STRIP SHOWS
- If the selected player is a goalie (isGoalie / position G) and the goalie list isn't empty → goalie list. Header "GOALIE · <surname>".
- Otherwise, by the current period on the Period row:
  - Pre → pre list
  - Post → post list
  - anything else → game list
- If the chosen list is empty, fall back to the game list. If that's empty too, show "+ Add faves", which opens the picker.
- Switch instantly when the period or the selected player changes, with a 120 ms crossfade on the words.
- Header shows "PRE-GAME", "IN-GAME · 1st period" (use the sport's own period name) or "POST-GAME".

C. EDITING
- The quick-verb picker gets a segmented control at the top: Pre · In-game · Post · Goalie. It edits the chosen list with the same add/remove/reorder behaviour and the same 12 limit.
- It opens on the list currently shown in the strip.
- The strip's "+ Add faves" and any existing "Edit faves" entry point open this picker.

D. SYNC
- Send all four lists in the remote session state: add `quickVerbSets: {pre, game, post, goalie}` next to the existing `quickVerbs`.
- Keep filling the old `quickVerbs` field with the list currently shown, for compatibility.
- Edits made on the phone or the Mac update both sides, the same as quickVerbs today (host, client, local facade).

PART 3 — HOLD A PLAYER, SLIDE TO A VERB
- On a player tile, press and hold for 320 ms. Light haptic, then a ring overlay appears centred on the finger:
  - The grid dims to 35% behind a rgba(8,10,12,.55) scrim.
  - In the centre: a 60 px teal circle showing the player (surname + number).
  - Around it, up to 8 verbs from the list the strip is showing right now (B): its first 8, in order, clockwise from the top.
  - Each verb is a 26 px pill (#242B32, radius 13, 12 px w600) placed on a radius of about 80–96 px. Pills are clamped so they stay inside the card.
- Keep the finger down and slide:
  - The pill under the finger highlights (teal fill + accentBright border + selection haptic), and a thin teal line runs from the centre to the finger.
  - Release on a verb → select that player AND that verb, exactly as if both were tapped. The ring closes.
  - Release on the centre circle, or anywhere that isn't a pill, without having moved more than 12 px → do what long-press does today (pin/unpin the player). Long-press pinning keeps working.
  - Release anywhere else → cancel, with no change.
- With no faves in the current list, holding behaves exactly like today (no ring).
- Respect Reduce Motion: no scale animation, just fade (100 ms).

CHECK
- Team page: no range labels. Tiles fill the space. The faves strip sits under the players, above ALSO.
- Period Pre shows the pre list, 1/2/3/OT shows in-game, Post shows post. Select a goalie and the goalie list shows. Select a skater and it goes back.
- An empty list falls back to in-game.
- The picker edits each list separately. Lists persist per sport and sync phone ↔ Mac.
- Hold a player → the ring appears. Slide to "Scores" and release: the player and verb are both selected, and the caption updates.
- Hold and release without sliding still pins/unpins as before.
- Nothing else on the remote or the Mac changes.
- flutter analyze passes with no new warnings.
