#!/bin/bash
# Re-sign a Release .app with Developer ID and notarize for distribution outside the App Store.
#
# Prerequisites:
#   1. Paid Apple Developer Program membership (active)
#   2. Developer ID Application certificate in Keychain (create at developer.apple.com)
#   3. Notary credentials stored once:
#        xcrun notarytool store-credentials "flofile-notarize" \
#          --apple-id "you@example.com" \
#          --team-id "468BFM5WRZ" \
#          --password "xxxx-xxxx-xxxx-xxxx"
#   Or run: ./tool/macos_setup_developer_id.sh
#
# Usage:
#   ./tool/macos_sign_and_notarize.sh "build/macos/Build/Products/Release/FloFile Beta.app"
#
# Env:
#   DEVELOPER_ID_SIGNING_IDENTITY  Full cert name (auto-detected if unset)
#   NOTARY_KEYCHAIN_PROFILE        Default: flofile-notarize
#   SKIP_NOTARIZE=1                Sign only, skip notarytool (local testing)
set -euo pipefail

APP_PATH="${1:-}"
if [ -z "$APP_PATH" ] || [ ! -d "$APP_PATH" ]; then
  echo "Usage: $0 <path-to-.app>" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENTITLEMENTS="$ROOT/macos/Runner/Release.entitlements"
NOTARY_PROFILE="${NOTARY_KEYCHAIN_PROFILE:-flofile-notarize}"

resolve_signing_identity() {
  if [ -n "${DEVELOPER_ID_SIGNING_IDENTITY:-}" ]; then
    echo "$DEVELOPER_ID_SIGNING_IDENTITY"
    return
  fi
  local found
  # Prefer the org team (DEVELOPMENT_TEAM from AppInfo.xcconfig) when multiple exist.
  local preferred_team
  preferred_team="$(grep '^DEVELOPMENT_TEAM' "$ROOT/macos/Runner/Configs/AppInfo.xcconfig" 2>/dev/null \
    | sed 's/.*= *//' | tr -d '[:space:]')"
  local lines
  lines="$(security find-identity -v -p codesigning 2>/dev/null | grep 'Developer ID Application:' || true)"
  if [ -n "$preferred_team" ]; then
    found="$(echo "$lines" | grep "($preferred_team)" | head -1 | grep -o '"[^"]*"' | tr -d '"')"
  fi
  if [ -z "${found:-}" ]; then
    found="$(echo "$lines" | head -1 | grep -o '"[^"]*"' | tr -d '"')"
  fi
  if [ -z "$found" ]; then
    echo "Error: No Developer ID Application certificate in Keychain." >&2
    echo "Run: ./tool/macos_setup_developer_id.sh" >&2
    exit 1
  fi
  echo "$found"
}

IDENTITY="$(resolve_signing_identity)"
echo "Signing identity: $IDENTITY"

if [ ! -f "$ENTITLEMENTS" ]; then
  echo "Error: entitlements not found: $ENTITLEMENTS" >&2
  exit 1
fi

# Xcode expands $(AppIdentifierPrefix) during the Flutter build; codesign does not.
# Capture the built app's entitlements before re-signing so release signing preserves
# Xcode-expanded identifiers, then strip debug/provisioning-sensitive entitlements.
ENTITLEMENTS_TMP="$(mktemp -t flofile_entitlements).plist"
NOTARY_ZIP=""
trap 'rm -f "$ENTITLEMENTS_TMP" ${NOTARY_ZIP:+"$NOTARY_ZIP"}' EXIT
if codesign -d --entitlements :- "$APP_PATH" > "$ENTITLEMENTS_TMP" 2>/dev/null \
    && ! grep -q 'AppIdentifierPrefix' "$ENTITLEMENTS_TMP" 2>/dev/null; then
  echo "Using entitlements from Flutter build (expanded identifiers)."
  # Strip get-task-allow: debug-only entitlement, forbidden in notarized release apps.
  /usr/libexec/PlistBuddy -c "Delete :com.apple.security.get-task-allow" "$ENTITLEMENTS_TMP" 2>/dev/null || true
  # Strip keychain-access-groups entirely: on macOS 26+, this entitlement requires a
  # provisioning profile even for Developer ID apps. GTMAppAuth is patched to use the
  # legacy file-based (login) keychain on macOS, so Google Sign-In works without it.
  /usr/libexec/PlistBuddy -c "Delete :keychain-access-groups" "$ENTITLEMENTS_TMP" 2>/dev/null || true
  # Strip provisioning-bound identifiers. Xcode automatic signing injects these when
  # DEVELOPMENT_TEAM is set, but on macOS 26+ a Developer ID app that carries them
  # without an embedded provisioning profile is refused by launchd (POSIX error 163).
  /usr/libexec/PlistBuddy -c "Delete :com.apple.application-identifier" "$ENTITLEMENTS_TMP" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Delete :com.apple.developer.team-identifier" "$ENTITLEMENTS_TMP" 2>/dev/null || true
  SIGN_ENTITLEMENTS="$ENTITLEMENTS_TMP"
else
  echo "Warning: built entitlements missing or unexpanded; falling back to $ENTITLEMENTS" >&2
  SIGN_ENTITLEMENTS="$ENTITLEMENTS"
fi

echo "Re-signing nested binaries..."
# Deepest paths first so bundle signatures stay valid.
while IFS= read -r -d '' item; do
  if file "$item" 2>/dev/null | grep -qE 'Mach-O|executable'; then
    codesign --force --options runtime --timestamp \
      --sign "$IDENTITY" "$item" 2>/dev/null || true
  fi
done < <(find "$APP_PATH/Contents" -type f \( -name "*.dylib" -o -perm -111 \) -print0 | sort -rz)

while IFS= read -r -d '' fw; do
  codesign --force --options runtime --timestamp \
    --sign "$IDENTITY" "$fw" 2>/dev/null || true
done < <(find "$APP_PATH/Contents/Frameworks" -maxdepth 1 -name "*.framework" -print0 2>/dev/null | sort -rz)

# The Claude connector is a compiled Dart program: under the hardened runtime
# macOS kills it without this entitlement.
MCP="$APP_PATH/Contents/Helpers/flofile-mcp"
if [ -f "$MCP" ]; then
  echo "Signing the Claude connector..."
  codesign --force --options runtime --timestamp \
    --entitlements "$ROOT/tool/flofile_mcp.entitlements" \
    --sign "$IDENTITY" "$MCP"
fi

echo "Signing app bundle..."
codesign --force --options runtime --timestamp \
  --entitlements "$SIGN_ENTITLEMENTS" \
  --sign "$IDENTITY" \
  "$APP_PATH"

echo "Verifying signature..."
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

if [ "${SKIP_NOTARIZE:-0}" = "1" ]; then
  echo "SKIP_NOTARIZE=1 — not submitting to Apple notary."
  spctl -a -vv "$APP_PATH" || true
  exit 0
fi

NOTARY_ZIP="$(mktemp -t flofile_notarize).zip"

echo "Zipping for notarization..."
ditto -c -k --keepParent "$APP_PATH" "$NOTARY_ZIP"

echo "Submitting to Apple notary (profile: $NOTARY_PROFILE)..."
xcrun notarytool submit "$NOTARY_ZIP" \
  --keychain-profile "$NOTARY_PROFILE" \
  --wait

echo "Stapling notarization ticket..."
xcrun stapler staple "$APP_PATH"
xcrun stapler validate "$APP_PATH"

echo "Gatekeeper assessment:"
spctl -a -vv "$APP_PATH"

echo "Done: $APP_PATH is signed and notarized."
