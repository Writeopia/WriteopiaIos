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
#   - for PUBLISH=1: gcloud signed in with write access to the buckets below (`gcloud auth login`).
#
# Environment: SPARKLE_PUBLIC_ED_KEY (required), NOTARY_PROFILE (default writeopia-notary),
# PUBLISH=1 to upload the DMG and the appcast, HOMEBREW_TAP=<path of a Writeopia/homebrew-tap
# checkout> to write the new version and sha256 into its Casks/writeopia.rb (not committed).
#
# Where it goes, like the .deb of the desktop app (Writeopia's publish-apt.yml):
#   gs://writeopia-apps-download2/mac/                 the canonical copy, every DMG kept
#   gs://writeopia-landing-page/apps-download/mac/     served as https://writeopia.io/apps-download/mac/
# The app reads its updates from https://writeopia.io/apps-download/mac/appcast.xml (SUFeedURL):
# never change that address, every installed copy has it.
#
# Out: build/direct/out/Writeopia-<version>.dmg and appcast.xml.
# The build number must grow with each release: Sparkle compares CFBundleVersion.

set -euo pipefail

VERSION="${1:?usage: release-mac-direct.sh <version> <build>}"
BUILD="${2:?usage: release-mac-direct.sh <version> <build>}"
: "${SPARKLE_PUBLIC_ED_KEY:?set SPARKLE_PUBLIC_ED_KEY to the public key of generate_keys -p}"
NOTARY_PROFILE="${NOTARY_PROFILE:-writeopia-notary}"
BASE_URL="https://writeopia.io/apps-download/mac/"
CANONICAL="gs://writeopia-apps-download2/mac"
SERVED="gs://writeopia-landing-page/apps-download/mac"
URL_MAP="http-lb-writeopia2"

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
curl -fsSL "${BASE_URL}appcast.xml" -o "$UPDATES/appcast.xml" || rm -f "$UPDATES/appcast.xml"
cp "$DMG" "$UPDATES/"
"$GENERATE_APPCAST" --download-url-prefix "$BASE_URL" "$UPDATES"
cp "$UPDATES/appcast.xml" "$OUT/appcast.xml"

SHA256="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo
echo "Built $DMG"
echo "  sha256 $SHA256"
echo "Homebrew cask (Writeopia/homebrew-tap, Casks/writeopia.rb):"
echo "  version \"$VERSION\""
echo "  sha256 \"$SHA256\""

if [ -n "${HOMEBREW_TAP:-}" ]; then
  CASK="$HOMEBREW_TAP/Casks/writeopia.rb"
  # The first time, the cask is still the Compose desktop app's: the native app takes its place.
  grep -q "apps-download/mac/" "$CASK" 2>/dev/null || cp "$ROOT/distribution/homebrew/writeopia.rb" "$CASK"
  sed -i '' -E "s/^( *)version \".*\"/\1version \"$VERSION\"/; s/^( *)sha256 \".*\"/\1sha256 \"$SHA256\"/" "$CASK"
  echo "Updated $CASK (commit and push it once the DMG is online)"
fi

if [ "${PUBLISH:-0}" = "1" ]; then
  # The DMG first, then the feed: an app never reads an appcast whose DMG isn't there yet.
  # A DMG is never replaced (--no-clobber): a new build gets a new version.
  echo "==> Uploading"
  for bucket in "$CANONICAL" "$SERVED"; do
    gcloud storage cp --no-clobber --content-type=application/x-apple-diskimage "$DMG" "$bucket/"
  done
  for bucket in "$CANONICAL" "$SERVED"; do
    gcloud storage cp --cache-control=no-cache --content-type=application/xml "$OUT/appcast.xml" "$bucket/appcast.xml"
  done
  gcloud compute url-maps invalidate-cdn-cache "$URL_MAP" --path "/apps-download/mac/appcast.xml" --project writeopia --async
  echo "Online: ${BASE_URL}Writeopia-$VERSION.dmg and ${BASE_URL}appcast.xml"
else
  echo
  echo "To publish, run again with PUBLISH=1, or upload $DMG then $OUT/appcast.xml to $CANONICAL/ and $SERVED/."
fi
