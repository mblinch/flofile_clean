# Cursor prompt — Mobile captioning: header (Ingest + FTP status), FTP sheet, counter on photo, filmstrip

Mocks, all in `design/mobile/screens/`. Open them in the browser, or attach them to the Cursor chat:
- `Mobile Header FTP Status.html`: the header (Ingest left, FTP status middle, Share + gear right) and every FTP state
- `Mobile Ingest v3 - Thumbs.html` (Option 2, "Filmstrip"): counter on the photo, filmstrip, filename row
- `Mobile Ingest v2.html`: the Ingest importing and done states
- `Mobile FTP Sheet.html`: the sheet that opens from the FTP bar while sending (remove waiting files, stop sending, stopped state)

```
Update the MOBILE captioning screen (lib/screens/caption_v2/mobile/mobile_caption_workspace.dart) to match design/mobile/screens/Mobile Header FTP Status.html (header) and design/mobile/screens/Mobile Ingest v3 - Thumbs.html, Option 2 "Filmstrip" (photo, counter, filmstrip), with the Ingest states from design/mobile/screens/Mobile Ingest v2.html and the FTP sheet from design/mobile/screens/Mobile FTP Sheet.html. Phone layout only; desktop untouched. Use MobileDesign constants (mobile_design.dart) — accentSoft #20313C, accentEdge #3A6076, accentBright #5A8EAB, newWord #8FB8E8, captionedWord #6FA3C2, ok #7FD6A0, text / textSecondary / textMuted, line / line2. Phosphor icons (PhosphorIconsRegular / Bold). Don't change caption, save, IPTC or FTP logic.

1. HEADER (MobileCaptionHeader). Row order, left to right: INGEST pill · FTP STATUS pill (fills the remaining width) · Share · gear. Row padding 0 6 0 12, gap 6.
   - Remove the matchup / date / shot-time text completely. The TOR / CHA tabs and the caption already carry it.

   1a. INGEST PILL (far left). Replaces the unlabelled hardDrive IconButton. 28px tall, padding 8 left / 10 right, radius 8, fill accentSoft, 1px inset accentEdge border, PhosphorIconsRegular.trayArrowDown 15px in accentBright + "Ingest" 12px w600 text. Same onPressed (_ingestFromCard). Tooltip "Import picks from USB / SD card". Fixed width (doesn't flex).
   - States (driven by the controller):
     • Busy (controller.cardIngestBusy): pill not tappable. Behind the label, a progress fill (accent at ~30% opacity) grows left→right with a 2px accentBright line along the bottom edge. Label: "Scan…" until at least one match is found, then "<copied> / <matched>" with a bold arrowDown icon. matched can grow while scanning — that's fine.
       The controller doesn't keep these numbers today. Add `int cardIngestScanned = 0, cardIngestMatched = 0, cardIngestCopied = 0;` to CaptionV2Controller, set them inside the existing onProgress callback in ingestFromCard (next to cardIngestStatus), and reset them when an ingest starts and ends.
     • Done with new photos: pill switches to NEW style — fill newWord at 12%, 1px inset newWord at 55%, icon PhosphorIconsBold.sparkle and label "<N> new", both in newWord. Tapping it opens the photo grid (same as onViewThumbs) scrolled to the first new photo. The pill returns to the normal "Ingest" state once the user has opened the grid, or after the next save. Add a small `int cardIngestUnseen` (or similar) on the controller for this, set from result.copied.
     • Replace the current snackbar text with: "Imported N picks · M already in session" (M = result.skippedExisting; leave off the " · M…" part when it's 0) plus a "View" action that opens the grid like the pill. If nothing was copied: "No new picks on card", and the pill stays "Ingest". Errors keep showing result.error.

   1b. FTP STATUS PILL (middle, Expanded). 28px tall, radius 8, padding 8 left / 10 right, 12px w600, single line, ellipsis (the profile name truncates first). Tabular figures. States, read from the controller's existing transmit fields:
     • Idle (!transmitting, no unresolved failures): fill panel, no border. PhosphorIconsRegular.uploadSimple 14px textMuted, then the profile name (ftpProfileName, or "FTP" if empty) in text w600, then " · <sentCount> sent" in textMuted w500, and a small caretDown (11px textMuted) pinned right. Don't say "connected": the app only connects while sending. Tap → showFtpHistoryDialog for this session.
     • Sending (transmitting): fill panel, 1px inset accentEdge, text colour `text`. PhosphorIconsBold.arrowUp in accentBright with a gentle 1s vertical bob. Label "Sending <ftpBatchIndex> of <ftpBatchTotal>"; if ftpQueuedPaths extends beyond the batch, append " · +N". Behind the label, a fill (accent at ~18%) and a 2px accentBright line along the bottom, both at transmitProgress width. Tap → the new FTP SHEET (section 6).
     • Just sent (batch finished with no failures): fill ok at 10%, 1px inset ok at 45%, bold check icon + "Sent <N> · just now", all in ok. Show it for ~5 s, then return to Idle with the new sent count.
     • Failed (last batch had failures; use the batch result's failed paths / ftpHistory entries with success == false): fill danger at 10%, 1px inset danger at 45%, PhosphorIconsFill.warning + "<N> failed · Retry", all in danger. It STAYS in this state until the user retries or dismisses; never auto-clear it. Tap → a bottom sheet in the same style as the photo-grid confirm sheets, listing the failed filenames with a primary "Retry N" (re-queues those paths through the existing FTP send) and a "Dismiss" button.
     • Stopped (the user stopped a send; see section 6): fill gold at 10%, 1px inset gold at 40%, PhosphorIconsFill.pauseCircle + "Stopped · <sent> of <total> sent", all in gold. It stays until the user opens it or starts another send. Tap → the FTP sheet in its stopped state.
     • A new failure takes priority over "Just sent". Sending takes priority over everything else.
   - Ingest and FTP can both be busy at the same time; both pills show their own progress independently.

   1c. Share and gear buttons unchanged, 36×36 at the right end.

2. FRAME COUNTER ON THE PHOTO (_PhotoFrame / MobilePhotoCaptionSection)
   - Remove the "1 / 9" counter from the row under the photo.
   - Overlay it on the photo itself, bottom-left, inset 6px from the PHOTO's own corner (not the window's): on a vertical frame shown letterboxed it must sit on the picture, not in the black bars. Compute the displayed image rect (BoxFit.contain inside the window) and position from that.
   - Tag: 22px tall, padding 6 left / 7 right, radius 6, fill Color(0xD1101418) (rgba 16,20,24,.82), 1px inset rgba(232,238,244,.14), squares-four icon 12px textSecondary, current index 11px w700 text, " / total" 11px w600 textSecondary. Tabular figures.
   - Tapping it opens the photo grid (onViewThumbs).
   - When cardIngestUnseen > 0, the tag's border becomes newWord at 70% and its icon newWord.

3. FILMSTRIP (directly under the photo, above the filename row)
   Reuse lib/screens/caption_v2/widgets/mobile_photo_filmstrip.dart rather than writing a new strip. Add a compact variant (for example `compact: true`) so the edit-photo and other existing uses are untouched.
   - Row padding 6 top, 12 left/right. Strip takes the remaining width; on the right a fixed "All" button.
   - Thumbs: 42×42, gap 5, radius 6, BoxFit.cover, cacheWidth ~126. Non-current thumbs at 72% opacity. The current frame is at 100% with a 2px `text` (#E8EEF4) ring. It auto-scrolls to keep the current frame in view (the existing scroll logic already does this; keep it).
   - Status dot on each thumb, bottom-right, 7px, 1.5px dark ring (rgba 11,14,16,.85): captionedWord for FrameState.saved, ok for FrameState.sent, newWord for controller.isFromCard(path) that hasn't been captioned yet. No dot for untouched frames. Use frameStateFor(path).
   - Tap a thumb → controller.goToIndex(index). That's the existing behaviour, and picks are remembered via _rememberLeavingFrame, so no save is needed. Horizontal swipe scrolls the strip.
   - "All N" button: 42px tall, padding 0 10, radius 9, fill accentSoft, 1px inset accentEdge, squares-four icon 16px accentBright above the label "All N" (10px w700, text). Opens the photo grid (onViewThumbs).

4. ROW UNDER THE FILMSTRIP (filename row)
   - Remove the "Thumbs" _ChromeButton. The filmstrip's All button and the counter now open the grid.
   - Left: filename (10.5px w500 textMuted, ellipsis), then the shot time with a PhosphorIconsRegular.clock 11px icon, same style. Right: IPTC and Edit buttons unchanged.

5. Everything below (personality, caption, period, tabs, roster, Also chips, dock bar) stays as it is. The roster area loses about 48px to the filmstrip and should just scroll sooner. Don't shrink tiles to compensate.

6. FTP SHEET (new, mobile only). A modal bottom sheet over the captioning screen, opened by tapping the FTP status pill while sending or stopped. Don't use the desktop showFtpActiveDialog on phone.
   - Backdrop rgba(5,7,8,.62). Sheet fill chip (#1E242A), top radius 18, 1px top hairline line2, grab handle 36×4. Drag down or "Hide" closes it, and SENDING CONTINUES.
   - Header: "Sending to <profile>" (16px w700) and the host below (12px textSecondary); a 30px round close button (hover fill, x icon) on the right.
   - Batch line: "<done> of <total> sent" (done bold, text) on the left, "<n> to go" on the right, 12px w600 textSecondary; under it a 4px overall progress bar (input track, accentBright fill = transmitProgress).
   - One row per file in the current batch (sent, sending, then waiting, in order), min 58px, hairline between rows, padding 8 16:
     42×42 thumb (radius 6, cover) · filename (12px w600, ellipsis) over the USER PART of that frame's caption (11px textSecondary, ellipsis; verb in warm). Use the same caption spans as the captioning screen, not the full template text. Status on the right:
       • Sent: bold check + "Sent" in ok; the whole row at 70% opacity; no button (it's already delivered and can't be recalled).
       • Sending (ftpUploadingPath): row tinted accent at 8%; "62%" (11px w600 text) over a 56×3 progress bar (ftpActiveProgress[path]). No per-file stop.
       • Waiting (in ftpQueuedPaths): "Waiting" in textMuted + a 30×30 remove button (hover fill, bold x, radius 8). Tap removes that file from the queue immediately; the frame's state goes back to what it was (Captioned). Show a snackbar "Removed <last 6 digits> from queue" with "Undo", which puts it back at the end of the queue.
   - Footer, padding 12 16 10, two equal 48px buttons, radius 12: "Stop sending" (danger at 12% fill, 1px inset danger at 45%, danger text, stopCircle fill icon) and "Hide" (hover fill, text). Under them, 11px textMuted: "Hiding keeps it sending. Tap ✕ to pull a photo that hasn't gone yet."
   - "Stop sending" opens a confirm over the sheet (backdrop rgba(5,7,8,.72), same card + 52px buttons as the photo-grid confirm sheets): title "Stop sending?", line "<n> photos haven't reached Getty yet.", then a short list with icons: "✓ <sent> already sent stay sent" (ok), "✂ <last 6 digits> is cut off mid-upload, not delivered" (gold; only if something is on the wire), "✕ <waiting> waiting won't be sent" (textSecondary). Buttons: "Stop sending" (SOLID danger-tinted fill #3A1D1F, 1px inset danger at 50%, danger text) and "Keep sending" (chip fill, text). Confirm → controller.cancelFtp() (exists; it clears the queue and cancels the token).
   - After a stop: close the sheet, the FTP pill goes to the Stopped state, snackbar "Stopped. <n> not sent" with "Send them". "Send them", or tapping the Stopped pill → sheet → "Send remaining <n>" (primary gradient button in place of Stop sending), re-sends the unsent paths through transmitPaths(). Opening the sheet clears the Stopped state once it has been seen.
   - Controller additions (keep them small; don't restructure the FTP pipeline):
       • `void removeQueuedFtp(String path)`: removes the matching job from _ftpWait, decrements the session total so "x of y" stays right, notifyListeners. The file on the wire can't be removed this way.
       • Undo: re-queue that path with the same profile (transmitPaths([path]) is fine).
       • Keep the list of paths that didn't go out when cancelFtp() ends a session (cancelled + never started + cut off), plus the sent count, so the Stopped state and "Send remaining" have them. _finishFtpSession already knows `cancelled` and the failed paths; store what's needed in a small public field like `ftpStoppedUnsent`.

Check when done:
- Start a 5-photo send and tap the FTP bar: the sheet lists sent / sending / waiting rows with caption snippets. ✕ on a waiting row removes it (count becomes "x of 4"), and Undo puts it back. Hide keeps sending. Stop sending → confirm → it stops, the bar turns gold "Stopped · 2 of 5 sent", and "Send them" re-sends only the 3 that didn't go.
- Header reads Ingest · FTP status · Share · gear, with no matchup text. Send 5 frames: the FTP pill goes Sending 1 of 5 … 5 of 5, then Sent 5 · just now, then back to "Getty · N sent". Kill the network mid-send: it ends on "N failed · Retry" and stays there until you retry or dismiss.
- Swipe between a vertical and a horizontal frame: the counter stays on the picture's own corner in both.
- Run an ingest from a card reader: the pill shows Scan… then 4 / 12 with the fill growing, then "6 new". The counter total updates and its ring turns blue, and new frames show blue dots in the strip. Tapping the pill or View opens the grid on the first new frame, and the pill goes back to "Ingest".
- Tapping a filmstrip thumb moves to that frame without losing picks on the one you left.
```
