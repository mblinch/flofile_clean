#!/bin/bash
# Sparkle release: build, zip, sign from Keychain only, copy to docs/FloFileBeta.zip, update appcast.
# Usage: ./sparkle_release.sh [version]
#
# Apple signing: tool/macos_sign_and_notarize.sh (Developer ID + notarize + staple)
# Sparkle signing: Keychain only (sign_update -p). Set SIGN_UPDATE to override path.
# One-time notary setup:
#   xcrun notarytool store-credentials "flofile-notarize" \
#     --apple-id "you@example.com" --team-id "YOUR_TEAM_ID" \
#     --password "app-specific-password"
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Prefer pubspec `x.y.z+build` so Sparkle build matches CFBundleVersion (not 1013 from "1.0.13").
VERSION_ARG="${1:-}"
PUBSPEC_VER=$(grep '^version:' pubspec.yaml | sed 's/version: *//' | tr -d '\r\n')
[ -z "$PUBSPEC_VER" ] && PUBSPEC_VER="1.0.0+1"

if [ -n "$VERSION_ARG" ]; then
  if [[ "$VERSION_ARG" == *+* ]]; then
    VERSION="$VERSION_ARG"
  elif [[ "$PUBSPEC_VER" == "$VERSION_ARG"+* ]]; then
    VERSION="$PUBSPEC_VER"
  else
    VERSION="$VERSION_ARG"
  fi
else
  VERSION="$PUBSPEC_VER"
fi
[ -z "$VERSION" ] && VERSION="1.0.0+1"

SHORT_VERSION="${VERSION%%+*}"
if [[ "$VERSION" == *+* ]]; then
  SPARKLE_VERSION="${SPARKLE_VERSION:-${VERSION#*+}}"
else
  SPARKLE_VERSION="${SPARKLE_VERSION:-$(echo "$SHORT_VERSION" | sed 's/[^0-9]//g')}"
fi
[ -z "$SPARKLE_VERSION" ] && SPARKLE_VERSION="1"

APP_NAME="FloFile Beta"
APP_PATH="build/macos/Build/Products/Release/${APP_NAME}.app"
ZIP_NAME="FloFileBeta.zip"
RELEASE_DIR="build/release"
ZIP_PATH="$RELEASE_DIR/$ZIP_NAME"
APPCAST_PATH="docs/appcast.xml"
PAGES_BASE="https://mblinch.github.io/flofile_clean"
# Zip is hosted on GitHub Releases (docs/*.zip is gitignored; Pages can't serve the 50MB+ zip).
PAGES_ZIP_URL="https://github.com/mblinch/flofile_clean/releases/download/v${SHORT_VERSION}/FloFileBeta.zip"
DOCS_ZIP_PATH="docs/FloFileBeta.zip"

# sign_update: DerivedData if found, else tools/bin; override with SIGN_UPDATE
DERIVED_SIGN_UPDATE=$(find ~/Library/Developer/Xcode/DerivedData -name sign_update -type f 2>/dev/null | head -1)
SIGN_UPDATE="${SIGN_UPDATE:-${DERIVED_SIGN_UPDATE:-$SCRIPT_DIR/tools/bin/sign_update}}"

echo "=== Sparkle release: $SHORT_VERSION (build $SPARKLE_VERSION) ==="
echo ""

# 1) Icons (force app icon refresh in build)
if [ -f "generate_icons.sh" ]; then
  ./generate_icons.sh
fi
# Touch appiconset so Xcode doesn't use a cached icon
touch "macos/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json" 2>/dev/null || true

# 2) Build
# Apply the GTMAppAuth / Firebase Auth keychain patch so Google Sign-In works on
# macOS Developer ID builds (file-based login keychain, no provisioning profile).
# Packages must already be resolved — patching before resolve is a no-op and was
# why 2.0.0 shipped without the fix.
# FloFile 2.x ships Caption V2 by default (see caption_v2_flag.dart).
FLUTTER_MACOS_RELEASE_ARGS=(
  build macos --release
  --build-name="$SHORT_VERSION"
  --build-number="$SPARKLE_VERSION"
  --dart-define=CAPTION_V2=true
)
# Optional override of the built-in FloFile Sentry DSN (see lib/config/sentry_config.dart).
if [ -n "${SENTRY_DSN:-}" ]; then
  FLUTTER_MACOS_RELEASE_ARGS+=(--dart-define="SENTRY_DSN=$SENTRY_DSN")
fi

ensure_macos_keychain_patch() {
  local pods_helper="$SCRIPT_DIR/macos/Pods/GTMAppAuth/GTMAppAuth/Sources/KeychainStore/KeychainHelper.swift"
  local spm_helper="$SCRIPT_DIR/build/macos/SourcePackages/checkouts/GTMAppAuth/GTMAppAuth/Sources/KeychainStore/KeychainHelper.swift"
  if [ ! -f "$pods_helper" ] && [ ! -f "$spm_helper" ]; then
    echo "Fetching macOS packages (first compile; keychain patch applied after)..."
    flutter "${FLUTTER_MACOS_RELEASE_ARGS[@]}" || true
  fi
  if [ ! -f "$SCRIPT_DIR/tool/patch_gtm_keychain.sh" ]; then
    echo "Error: tool/patch_gtm_keychain.sh missing." >&2
    exit 1
  fi
  "$SCRIPT_DIR/tool/patch_gtm_keychain.sh"
}

keychain_patch_present() {
  local pods_helper="$SCRIPT_DIR/macos/Pods/GTMAppAuth/GTMAppAuth/Sources/KeychainStore/KeychainHelper.swift"
  local pods_firebase="$SCRIPT_DIR/macos/Pods/FirebaseAuth/FirebaseAuth/Sources/Swift/Storage/AuthKeychainServices.swift"
  local pods_storage="$SCRIPT_DIR/macos/Pods/FirebaseAuth/FirebaseAuth/Sources/Swift/Storage/AuthKeychainStorageReal.swift"
  local spm_helper="$SCRIPT_DIR/build/macos/SourcePackages/checkouts/GTMAppAuth/GTMAppAuth/Sources/KeychainStore/KeychainHelper.swift"
  local spm_firebase="$SCRIPT_DIR/build/macos/SourcePackages/checkouts/firebase-ios-sdk/FirebaseAuth/Sources/Swift/Storage/AuthKeychainServices.swift"
  local spm_storage="$SCRIPT_DIR/build/macos/SourcePackages/checkouts/firebase-ios-sdk/FirebaseAuth/Sources/Swift/Storage/AuthKeychainStorageReal.swift"
  if [ -f "$pods_helper" ] && [ -f "$pods_firebase" ] && [ -f "$pods_storage" ]; then
    grep -q 'FloFile patch' "$pods_helper" &&
      grep -q 'FloFile patch' "$pods_firebase" &&
      grep -q 'FloFile patch: file-backed Auth storage' "$pods_storage"
    return $?
  fi
  if [ -f "$spm_helper" ] && [ -f "$spm_firebase" ] && [ -f "$spm_storage" ]; then
    grep -q 'FloFile patch' "$spm_helper" &&
      grep -q 'FloFile patch' "$spm_firebase" &&
      grep -q 'FloFile patch: file-backed Auth storage' "$spm_storage"
    return $?
  fi
  return 1
}

ensure_macos_keychain_patch
echo "Building macOS app with keychain patch..."
flutter "${FLUTTER_MACOS_RELEASE_ARGS[@]}"

# flutter build can refresh SPM checkouts; re-patch + rebuild once if needed.
if ! keychain_patch_present; then
  echo "Keychain patch missing after build — re-applying and rebuilding..."
  ensure_macos_keychain_patch
  flutter "${FLUTTER_MACOS_RELEASE_ARGS[@]}"
fi
if ! keychain_patch_present; then
  echo "Error: keychain patch did not stick. Aborting release." >&2
  exit 1
fi
echo "Keychain patch verified in SPM sources."

# 2b) Upload debug symbols to Sentry (readable stack traces for this release).
# Requires SENTRY_AUTH_TOKEN in the environment. Skips cleanly if unset.
SENTRY_RELEASE_NAME="${SHORT_VERSION}+${SPARKLE_VERSION}"
if [ -n "${SENTRY_AUTH_TOKEN:-}" ]; then
  echo "Uploading Sentry debug symbols for release $SENTRY_RELEASE_NAME..."
  export SENTRY_RELEASE="$SENTRY_RELEASE_NAME"
  export SENTRY_DIST="${SPARKLE_VERSION}"
  # Matches options.release in CrashReportingService (version+buildNumber).
  if dart run sentry_dart_plugin; then
    echo "Sentry symbols uploaded."
  else
    echo "Warning: Sentry symbol upload failed (release continues)." >&2
  fi
else
  echo "Skipping Sentry symbol upload (set SENTRY_AUTH_TOKEN to enable)."
fi

# 3) ExifTool libs
RES_DIR="$APP_PATH/Contents/Resources"
EXIF_PREFIX="$(brew --prefix exiftool 2>/dev/null || true)"
[ -z "$EXIF_PREFIX" ] && EXIF_PREFIX="$(ls -d /opt/homebrew/Cellar/exiftool/* 2>/dev/null | sort -V | tail -1 || true)"
LIB_SRC="${EXIF_PREFIX}/libexec/lib/perl5"
if [ -d "$LIB_SRC" ]; then
  mkdir -p "$RES_DIR/exiftool_lib"
  rsync -a "$LIB_SRC/" "$RES_DIR/exiftool_lib/"
fi

# 3b) Claude connector program (the app copies it to its support folder).
echo "Building the Claude connector..."
mkdir -p "$APP_PATH/Contents/Helpers"
dart compile exe tool/flofile_mcp.dart -o "$APP_PATH/Contents/Helpers/flofile-mcp"

# 4) Developer ID sign + notarize (required for distribution outside App Store)
echo "Signing and notarizing with Developer ID..."
"$SCRIPT_DIR/tool/macos_sign_and_notarize.sh" "$APP_PATH"

# The signed connector must start: macOS kills it when an entitlement is missing.
if ! echo '{"jsonrpc":"2.0","id":1,"method":"ping"}' \
    | "$APP_PATH/Contents/Helpers/flofile-mcp" 2>/dev/null | grep -q '"id":1'; then
  echo "Error: the signed Claude connector does not run. Aborting release." >&2
  exit 1
fi
echo "Claude connector runs."

# 5) Zip (this exact zip is Sparkle-signed and copied to docs/)
mkdir -p "$RELEASE_DIR"
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_PATH"
ZIP_BYTES=$(stat -f%z "$ZIP_PATH" 2>/dev/null || stat -c%s "$ZIP_PATH" 2>/dev/null)
echo "Zip: $ZIP_PATH ($ZIP_BYTES bytes)"

# 6) Sign with Keychain only (sign_update -p on that exact zip)
if [ ! -x "$SIGN_UPDATE" ]; then
  echo "Error: sign_update not found at $SIGN_UPDATE. Set SIGN_UPDATE to your path (e.g. DerivedData)." >&2
  exit 1
fi
echo "Signing with Sparkle (Keychain)..."
ED_SIGNATURE=$("$SIGN_UPDATE" -p "$ZIP_PATH" 2>/dev/null | tr -d '\n\r')
if [ -z "$ED_SIGNATURE" ]; then
  echo "Error: sign_update produced no signature. Keychain key must match SUPublicEDKey in Info.plist." >&2
  exit 1
fi
echo "Signed for Sparkle."

# 7) Copy that exact same signed zip to docs/FloFileBeta.zip
cp "$ZIP_PATH" "$DOCS_ZIP_PATH"
echo "Copied zip to $DOCS_ZIP_PATH"

# 8) Update appcast: insert new item after </language> with exact length and sparkle:edSignature
PUB_DATE=$(date -u +"%a, %d %b %Y %H:%M:%S %z")
NEW_ITEM_FILE="$RELEASE_DIR/appcast_item.xml"
mkdir -p "$RELEASE_DIR"
cat > "$NEW_ITEM_FILE" << ENCLOSURE
    <item>
      <title>Version ${SHORT_VERSION}</title>
      <pubDate>${PUB_DATE}</pubDate>
      <sparkle:version>${SPARKLE_VERSION}</sparkle:version>
      <sparkle:shortVersionString>${SHORT_VERSION}</sparkle:shortVersionString>
      <enclosure
        url="${PAGES_ZIP_URL}"
        type="application/octet-stream"
        length="${ZIP_BYTES}" sparkle:edSignature="${ED_SIGNATURE}" />
    </item>
ENCLOSURE

if [ -f "$APPCAST_PATH" ]; then
  sed -e "/<\/language>/r $NEW_ITEM_FILE" "$APPCAST_PATH" > "$APPCAST_PATH.tmp" && mv "$APPCAST_PATH.tmp" "$APPCAST_PATH"
  echo "Updated $APPCAST_PATH"
fi

# 9) Upload zip to GitHub Releases (appcast points here; Pages can't host the zip).
if command -v gh >/dev/null 2>&1; then
  if gh release view "v${SHORT_VERSION}" >/dev/null 2>&1; then
    echo "Release v${SHORT_VERSION} already exists; uploading zip asset..."
    gh release upload "v${SHORT_VERSION}" "$DOCS_ZIP_PATH" --clobber
  else
    echo "Creating GitHub release v${SHORT_VERSION}..."
    gh release create "v${SHORT_VERSION}" "$DOCS_ZIP_PATH" \
      --title "FloFile Beta ${SHORT_VERSION}" \
      --notes "Release ${SHORT_VERSION} (build ${SPARKLE_VERSION})."
  fi
else
  echo "Warning: gh not found. Create release manually and upload $DOCS_ZIP_PATH."
fi

echo ""
echo "Next: commit and push docs/appcast.xml (and pubspec.yaml)"
echo "  git add docs/appcast.xml pubspec.yaml && git commit -m 'Release ${SHORT_VERSION}' && git push origin main"
echo "Done."
