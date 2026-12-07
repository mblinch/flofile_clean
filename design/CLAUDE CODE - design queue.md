# FloFile Captions: design queue for Claude Code

You're implementing finished design work in this Flutter app. Each item below has a **prompt** (what to change) and an **HTML mock** (what it must look like), both under `design/`. Open the HTML in a browser or read its CSS for exact sizes and colours. The prompt is the spec, and the mock settles anything the prompt leaves open.

## Ground rules

1. **Look and layout only.** Unless a prompt says otherwise, every button, shortcut, callback, condition and setting keeps its current behaviour. Never delete a feature to make room; move it (usually into a ⋯ menu) as the prompt says.
2. **Check what's already done first.** Some of these may already be in the code (they were handed to Cursor earlier). Before each item, read the files it names and compare them with the mock. Skip what already matches and do only the gaps. Say which items you found already done.
3. **Later items win.** If two prompts disagree, follow the one listed later in this file. Superseded prompts are listed at the bottom: don't implement them.
4. **Palette.** Dark UI, teal accent, no orange or gold anywhere in the remote or the new desktop pieces. Use the existing `FfTokens`, and add a token only when a colour is missing:
   - bg #101315 / #0B0E10, panel #181D22, chip #1E242A, tile #242B32
   - accent #4A7A96, accentBright #5A8EAB, accentSoft #20313C, accentEdge #3A6076
   - teal text #8EC8E6 / #CFE7F3
   - icons are Phosphor
5. **One item at a time.** After each one, run `flutter analyze` and fix any new warnings. Then give a short summary: files touched, and anything in the prompt you couldn't do or had to interpret.
6. **Don't touch `design/`.** It's reference only.
7. **Git:** don't commit, push or make branches unless I ask.
8. If something in a prompt doesn't match the real code (a file or class name has changed, say), find the right place and tell me. Don't guess silently.

## Queue (do in this order)

### A. Desktop: Captioning screen
1. `design/desktop/Cursor prompt - Desktop caption box polish.md` (mock: `Desktop caption box.html`)
2. `design/desktop/Cursor prompt - Desktop captioning clean.md` (mock: `Desktop captioning clean.html`). **This is the latest desktop Captioning spec and it wins over #1.** Key points:
   - The caption title "Caption" uses the same text style as the Firebar, with the pencil beside it.
   - The Firebar has its own full-width line.
   - Toolbar: ‹ Save, then Copy/Paste/Paste last/History, then Save ⌘↵ › right against them, then space, then Photoshelter/FTP. The toolbar Refresh button is removed.
   - Each panel has one header with search, star and ⋯.
   - Faves get NO teal highlight in the verb list.

### B. Desktop: Big Picture (Visual Layout)
3. `design/desktop/Cursor prompt - Big Picture panel grouping.md` (mock: `Big Picture panel grouping.html`)
4. `design/desktop/Cursor prompt - Big Picture verb list.md` (mock: `Big Picture verb list.html`)
5. `design/desktop/Cursor prompt - Big Picture pins under tabs.md` (mock: `Big Picture pinned under tabs.html`)

### C. Desktop: title bar and menus
6. `design/desktop/Cursor prompt - Account menu polish.md` (mock: `Account menu.html`). The New session button goes at the top, Layout becomes an Info | Visual switch, and the admin tools sit in an inset panel.
7. `design/desktop/Cursor prompt - Remote status chip.md` (mock: `Remote status chip.html`). It replaces "Remote mode - ready - Phone".

### D. Phone Bluetooth remote (`lib/screens/caption_v2/mobile/mobile_bluetooth_remote.dart`, which Big Picture also uses)
8. `design/mobile/Cursor prompt - Remote design polish.md` (mock: `mobile/screens/Remote polish.html`)
9. `design/mobile/Cursor prompt - Remote caption box.md` (mock: `mobile/screens/Remote caption box.html`)
10. `design/mobile/Cursor prompt - Remote verbs page.md` (mock: `mobile/screens/Remote verbs page.html`). Full-width A–Z list, with pins in a slim row under the tabs. **Exception:** the desktop decision is that faves get no teal highlight. Before you colour faves teal on the phone, ask me whether the phone should match the desktop.
11. `design/mobile/Cursor prompt - Remote team page smart faves.md` (mock: `mobile/screens/Remote smart faves.html`)
12. Hold-for-verb picker. **Do only one of these, and ask me which before starting:**
    - `design/mobile/Cursor prompt - Remote verb wheel.md`: the GTA-style wheel, using the final HUD rim look in section 4b (mock: `mobile/screens/Remote verb wheel hud.html`)
    - `design/mobile/Cursor prompt - Remote verb list popover.md`: the straight-list alternative (mock: `mobile/screens/Remote verb list popover.html`)

### E. Loading
13. `design/loading/Cursor prompt - Moonrise session loading.md` (mock: `loading/FloFile moonrise loading.html`). The moon rises with real image-loading progress.

## Superseded: don't implement
- `design/mobile/Cursor prompt - Remote faves.md` and `Cursor prompt - Remote quick verbs.md`: replaced by #10 and #11.
- Any older verb-list or pins prompt for the remote: replaced by #10.
- The wheel mocks `Remote verb wheel glass.html` and `Remote verb wheel categories.html`: earlier rounds. Use only the references the wheel prompt names: `Remote verb wheel.html`, `Remote verb wheel ring.html` for the ring layout and gaps, and `Remote verb wheel hud.html` for the final look (section 4b).

## When you're done
Give me one list: each item, with done / already done / skipped (why), plus any questions.
