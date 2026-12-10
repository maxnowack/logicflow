#!/bin/bash
# Builds, signs, notarizes and staples the LogicFlow DMG (docs/RELEASE.md §"Release procedure").
#
#   scripts/release.sh <output dir>
#
# Needs a Developer ID Application certificate of team 95ZC649QPM in the keychain and an
# App Store Connect API key: ASC_KEY_ID and ASC_ISSUER_ID, and either ASC_KEY_PATH (the .p8)
# or ASC_KEY_KEYCHAIN_ITEM (a login keychain generic password holding it). The key is
# written to a file only this user can read and removed when the script ends.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="$(mkdir -p "${1:?usage: release.sh <output dir>}" && cd "$1" && pwd)"
: "${ASC_KEY_ID:?set ASC_KEY_ID}" "${ASC_ISSUER_ID:?set ASC_ISSUER_ID}"
TEAM=95ZC649QPM
IDENTITY="Developer ID Application"

key="${ASC_KEY_PATH:-}"
if [ -z "$key" ]; then
  : "${ASC_KEY_KEYCHAIN_ITEM:?set ASC_KEY_PATH or ASC_KEY_KEYCHAIN_ITEM}"
  key="$(mktemp -t logicflow-asc-key)"; trap 'rm -f "$key"' EXIT INT TERM; chmod 600 "$key"
  secret="$(security find-generic-password -s "$ASC_KEY_KEYCHAIN_ITEM" -w)"
  # `security` prints a value with line breaks as hex.
  if printf '%s' "$secret" | grep -Eq '^([0-9a-f]{2})+$'; then printf '%s' "$secret" | xxd -r -p >"$key"
  else printf '%s\n' "$secret" >"$key"; fi
  unset secret
  if ! grep -q 'BEGIN PRIVATE KEY' "$key"; then
    body="$(tr -d ' \n' <"$key")"
    printf -- '-----BEGIN PRIVATE KEY-----\n%s\n-----END PRIVATE KEY-----\n' "$body" >"$key"; unset body
  fi
fi

DERIVED="$OUT/build"
# CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO: `xcodebuild build` otherwise adds get-task-allow,
# which notarization rejects.
xcodebuild -project LogicFlow.xcodeproj -scheme LogicFlow -configuration Release \
  -destination "generic/platform=macOS" -derivedDataPath "$DERIVED" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$TEAM" \
  PROVISIONING_PROFILE_SPECIFIER= OTHER_CODE_SIGN_FLAGS="--timestamp" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build -quiet

APP="$DERIVED/Build/Products/Release/LogicFlow.app"
VERSION="$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")"
codesign --verify --deep --strict "$APP"

STAGE="$OUT/dmg"; DMG="$OUT/LogicFlow-$VERSION.dmg"
rm -rf "$STAGE" "$DMG"; mkdir -p "$STAGE"
ditto "$APP" "$STAGE/LogicFlow.app"; ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "LogicFlow $VERSION" -srcfolder "$STAGE" -format ULFO -fs APFS "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --sign "$IDENTITY: Max Nowack ($TEAM)" --timestamp "$DMG"

xcrun notarytool submit "$DMG" --key "$key" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait \
  | tee "$OUT/notarization.txt"
grep -q "status: Accepted" "$OUT/notarization.txt" || { echo "error: notarization was not accepted; see notarytool log" >&2; exit 1; }
xcrun stapler staple "$DMG"
spctl -a -vv -t open --context context:primary-signature "$DMG"
shasum -a 256 "$DMG" | tee "$DMG.sha256"
