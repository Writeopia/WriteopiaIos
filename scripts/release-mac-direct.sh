#!/usr/bin/env bash
# Builds the Mac app published outside the App Store (target WriteopiaDirect: Stripe, Sparkle),
# signed with Developer ID, notarized and stapled, as a DMG, and writes the Sparkle appcast.
#
#   scripts/release-mac-direct.sh <version> <build>      e.g. 1.6.0 206
#
# Needs, once on this Mac (see README "Mac app outside the App Store"):
#   - a "Developer ID Application" certificate of team XS9T33P62D in the keychain;
#   - a notarytool profile: xcrun notarytool store-credentials writeopia-notary --apple-id … --team-id XS9T33P62D
#   - Sparkle's EdDSA private key in the login keychain (Sparkle's generate_keys), and its public
#     key in SPARKLE_PUBLIC_ED_KEY (printed by `generate_keys -p`).
#
# Environment: SPARKLE_PUBLIC_ED_KEY (required), NOTARY_PROFILE (default writeopia-notary),
# PUBLISH=1 to create the GitHub release mac-v<version> with gh (needs `gh auth login`).
#
# Out: build/direct/out/Writeopia-<version>.dmg and appcast.xml, the two assets of the release.
# The build number must grow with each release: Sparkle compares CFBundleVersion.

set -euo pipefail

VERSION="${1:?usage: release-mac-direct.sh <version> <build>}"
BUILD="${2:?usage: release-mac-direct.sh <version> <build>}"
: "${SPARKLE_PUBLIC_ED_KEY:?set SPARKLE_PUBLIC_ED_KEY to the public key of generate_keys -p}"
NOTARY_PROFILE="${NOTARY_PROFILE:-writeopia-notary}"
REPO="Writeopia/WriteopiaIos"
TAG="mac-v$VERSION"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$ROOT/build/direct"
DERIVED="$WORK/DerivedData"
ARCHIVE="$WORK/Writeopia.xcarchive"
EXPORT="$WORK/export"
OUT="$WORK/out"
DMG="$OUT/Writeopia-$VERSION.dmg"

rm -rf "$ARCHIVE" "$EXPORT" "$OUT"
mkdir -p "$OUT"

echo "==> Archiving WriteopiaDirect $VERSION ($BUILD)"
xcodebuild archive \
  -project "$ROOT/iosAppNat.xcodeproj" \
  -scheme WriteopiaDirect \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "$DERIVED" \
  -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD" \
  SPARKLE_PUBLIC_ED_KEY="$SPARKLE_PUBLIC_ED_KEY"

echo "==> Exporting with Developer ID"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT" \
  -exportOptionsPlist "$ROOT/distribution/ExportOptions-DeveloperID.plist" \
  -allowProvisioningUpdates
APP="$EXPORT/Writeopia.app"

# Refuse an app that would never update or sells the wrong way.
[ "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$APP/Contents/Info.plist")" = "$SPARKLE_PUBLIC_ED_KEY" ]
[ -d "$APP/Contents/Frameworks/Sparkle.framework" ]
codesign --verify --deep --strict "$APP"

notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
}

echo "==> Notarizing the app"
ditto -c -k --keepParent "$APP" "$WORK/Writeopia.zip"
notarize "$WORK/Writeopia.zip"
xcrun stapler staple "$APP"

echo "==> Making the DMG"
STAGE="$WORK/dmg"
rm -rf "$STAGE" && mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Writeopia.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname Writeopia -srcfolder "$STAGE" -ov -format UDZO "$DMG"
IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*(XS9T33P62D)\)".*/\1/p' | head -1)"
[ -n "$IDENTITY" ] || { echo "No Developer ID Application certificate of XS9T33P62D in the keychain" >&2; exit 1; }
codesign --sign "$IDENTITY" --timestamp "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"

echo "==> Writing the appcast"
GENERATE_APPCAST="$(find "$DERIVED/SourcePackages/artifacts" -path '*/Sparkle/bin/generate_appcast' -type f | head -1)"
[ -x "$GENERATE_APPCAST" ] || { echo "generate_appcast not found under $DERIVED/SourcePackages/artifacts" >&2; exit 1; }
UPDATES="$WORK/updates"
rm -rf "$UPDATES" && mkdir -p "$UPDATES"
# The feed of the last release, so its entries stay in the new one.
curl -fsSL "https://github.com/$REPO/releases/latest/download/appcast.xml" -o "$UPDATES/appcast.xml" || rm -f "$UPDATES/appcast.xml"
cp "$DMG" "$UPDATES/"
"$GENERATE_APPCAST" --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" "$UPDATES"
cp "$UPDATES/appcast.xml" "$OUT/appcast.xml"

SHA256="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo
echo "Built $DMG"
echo "  sha256 $SHA256"
echo "Homebrew cask (Writeopia/homebrew-tap, Casks/writeopia.rb):"
echo "  version \"$VERSION\""
echo "  sha256 \"$SHA256\""

if [ "${PUBLISH:-0}" = "1" ]; then
  echo "==> Creating the GitHub release $TAG"
  gh release create "$TAG" "$DMG" "$OUT/appcast.xml" --repo "$REPO" --title "Writeopia for Mac $VERSION" --notes "Writeopia for Mac $VERSION ($BUILD)." --latest
else
  echo
  echo "To publish: gh release create $TAG \"$DMG\" \"$OUT/appcast.xml\" --repo $REPO --title \"Writeopia for Mac $VERSION\" --latest"
fi
