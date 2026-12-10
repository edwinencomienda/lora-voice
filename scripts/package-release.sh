#!/usr/bin/env bash
# Builds a universal, Developer ID–signed, notarized "Lora Voice.app" and packages it as
# build/LoraVoice.dmg and build/LoraVoice.zip, ready to attach to a GitHub release.
# The release workflow (.github/workflows/release.yml) runs this on every tag; run it
# locally (or `make prod`) to build a notarized DMG without releasing.
#
# Credentials come from the environment or from .env.prod (gitignored; see .env.example):
#   SIGN_IDENTITY     "Developer ID Application: Name (TEAMID)". Optional: falls back to a
#                     Developer ID CODESIGN_IDENTITY, then to the first Developer ID
#                     Application identity in the keychain.
#   APPLE_API_KEY     path to the App Store Connect API key (.p8)
#   APPLE_API_KEY_ID  the key's 10-character ID
#   APPLE_API_ISSUER  the issuer UUID
#
# Usage: scripts/package-release.sh          (build, sign, notarize, package)
#        scripts/package-release.sh --check  (only check the credentials)
# See docs/RELEASING.md.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "✗ $*" >&2; exit 1; }

# .env.prod is also read by Make, so values may be unquoted and contain spaces. Parse it as
# literal KEY=VALUE lines instead of sourcing it as shell.
if [[ -f .env.prod ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*([A-Z_][A-Z0-9_]*)[[:space:]]*=[[:space:]]*(.*)$ ]] || continue
    key="${BASH_REMATCH[1]}"
    value="${BASH_REMATCH[2]%"${BASH_REMATCH[2]##*[![:space:]]}"}"
    if [[ "$value" =~ ^\"(.*)\"$ || "$value" =~ ^\'(.*)\'$ ]]; then value="${BASH_REMATCH[1]}"; fi
    export "$key=$value"
  done < .env.prod
fi

if [[ -z "${SIGN_IDENTITY:-}" && "${CODESIGN_IDENTITY:-}" == "Developer ID Application:"* ]]; then
  SIGN_IDENTITY="$CODESIGN_IDENTITY"
fi
SIGN_IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
  | sed -n 's/.*"\(Developer ID Application:.*\)"/\1/p' | head -1)}"
[[ "$SIGN_IDENTITY" == "Developer ID Application:"* ]] \
  || fail "No Developer ID Application identity (set SIGN_IDENTITY or install the certificate)"
for var in APPLE_API_KEY APPLE_API_KEY_ID APPLE_API_ISSUER; do
  [[ -n "${!var:-}" ]] || fail "$var isn't set (see .env.example)"
done
[[ -f "$APPLE_API_KEY" ]] || fail "APPLE_API_KEY doesn't point to a file"

if [[ "${1:-}" == "--check" ]]; then
  echo "✓ Signing as $SIGN_IDENTITY; notarization credentials set"
  exit 0
fi

BUNDLE_ID=com.edwinencomienda.loravoice
ENTITLEMENTS=Sources/LoraVoice/Resources/LoraVoice.entitlements
APP="build/Lora Voice.app"
DMG=build/LoraVoice.dmg
ZIP=build/LoraVoice.zip
notarize() {
  xcrun notarytool submit "$1" --wait \
    --key "$APPLE_API_KEY" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER"
}

echo "==> Building (universal)"
make bundle UNIVERSAL=1 CODESIGN_IDENTITY="$SIGN_IDENTITY"
rm -rf build
mkdir -p build
ditto .build/LoraVoice.app "$APP"

echo "==> Signing with $SIGN_IDENTITY"
# Hardened runtime and a secure timestamp, which notarization requires.
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" \
  --identifier "$BUNDLE_ID" --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Notarizing the app"
ditto -c -k --keepParent "$APP" "$ZIP"
notarize "$ZIP"
xcrun stapler staple "$APP"
# Re-zip so the download carries the stapled ticket.
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "==> Creating the DMG"
STAGING=build/dmg-staging
rm -rf "$STAGING" "$DMG"
mkdir -p "$STAGING"
ditto --noextattr --noqtn "$APP" "$STAGING/Lora Voice.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "Lora Voice" -srcfolder "$STAGING" -ov -format UDZO "$DMG"
rm -rf "$STAGING"
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"

echo "==> Notarizing the DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"

echo "✓ Built $DMG and $ZIP"
