# Windows updates

macOS uses **Sparkle** (`docs/appcast.xml`). Windows uses a Dart appcast checker against `docs/windows_appcast.xml` (same Pages site).

## What the app does today

On Windows, FloFile:

1. Fetches `https://mblinch.github.io/flofile_clean/windows_appcast.xml` at startup (and via Settings → Check for updates).
2. Compares `sparkle:version` (build number) to `PackageInfo.buildNumber`.
3. If newer, offers **Download** (opens the enclosure URL in the browser). The user quits and replaces the install.

This is intentional until you ship a signed Windows installer + WinSparkle-style silent replace. Download-and-replace is enough for beta.

## Shipping a Windows build

```bash
flutter build windows --release \
  --build-name=2.0.66 \
  --build-number=266
# Zip the build/windows/x64/runner/Release folder → FloFileBeta-Windows.zip
# Upload to GitHub Release v2.0.66
```

Then prepend an `<item>` to `docs/windows_appcast.xml` (same fields as the Mac appcast) and push so GitHub Pages updates.

## Later (optional polish)

- Inno Setup / MSIX installer
- `auto_updater` / WinSparkle for in-place install
- Code signing with a Windows Authenticode cert
