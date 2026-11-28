# FloFile Beta notes

Copy relevant bullets into Sparkle / GitHub release notes for each beta build.

## Unreleased

- **FTP passwords:** Stored in the macOS Keychain / Windows Credential Locker instead of plain preferences. Passwords are no longer synced to Firebase — only host/user/path settings sync across devices (re-enter the password once per machine).
- **Crash reports:** Sparkle releases can upload Sentry debug symbols so stack traces show real file/line names (set `SENTRY_AUTH_TOKEN` before `./sparkle_release.sh`).
- **Account / billing (scaffold):** Settings → Account shows subscription status, Subscribe / Manage / Cancel, device seats (2 computers · 1 iOS · 1 Android), and Delete account. Enforcement stays off until Paddle webhooks are live (`docs/BILLING_SETUP.md`).
- **Windows updates:** On Windows, FloFile checks `windows_appcast.xml` at startup and from Settings → Check for updates, then opens the download URL when a newer build exists (`docs/WINDOWS_UPDATE.md`).

## 2.0.53

- **Firebar shorthand:** Type names, jersey codes (`h34` / `v88`), and verbs in one line; suggestions overlay under the field with a dimmed board behind them.
- **Firebar picks:** Already-selected players are hidden from suggestions so you can’t pick them twice.

## 2.0.51

- **Google Sign-In:** If macOS Keychain leftovers break sign-in, FloFile clears them and retries automatically — no Keychain Access steps for users.

## 2.0.50

- **Accessibility:** VoiceOver / UI-test Semantics labels on setup, caption controls, and dialogs (including Save & Next and player rows like “Home 34 Auston Matthews”).
- **Crash / bug reports:** Settings → Application → **Send crash reports** (on by default in beta). Account menu / Settings → **Report a problem**. Uses Sentry on macOS and Windows. Includes app version, OS, screen, wire, IPTC mode, and league only — never captions, IPTC values, paths, photos, screenshots, or email.
- **Player codes:** Type `h34` / `v88` (or `hh` / `vv`) on the caption screen to select home/visitor jersey numbers. Also works in the caption box and Firebar.

## Crash / bug reports (Settings)

- **Send crash reports** is on by default in beta (Settings → Application → Modes).
- **Report a problem** is in the account menu and under Settings → Application.
- Reports go to Sentry (macOS and Windows). Firebase Crashlytics is not used — it does not support Flutter Windows.
- Included: app version, OS, screen name, selected wire, IPTC mode, league, plus the user’s written description (paths/emails/filenames scrubbed).
- Never included: caption text, IPTC field values, file names/paths, photos, screenshots, or email.
- Turn the toggle off anytime to stop sending.

## Build with reporting

The FloFile Sentry DSN is built into the app by default (beta). Normal
`flutter run` / Sparkle builds can send crashes and “Report a problem” reports.

Override or disable at build time if needed:

```bash
flutter run -d macos --dart-define=SENTRY_DSN=https://…   # override
flutter run -d macos --dart-define=SENTRY_DSN=            # disable network reporting
```

Users can also turn off Settings → Application → **Send crash reports**.
