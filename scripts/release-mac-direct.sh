#!/usr/bin/env bash
# Builds the Mac app published outside the App Store (target WriteopiaDirect: Stripe, Sparkle),
# signed with Developer ID, notarized and stapled, as a DMG, and writes the Sparkle appcast.
#
#   scripts/release-mac-direct.sh <version> <build>      e.g. 1.6.0 206
#
# CI runs it too: .github/workflows/release-mac-direct.yml, on a tag mac-v<version>.
#
# Signing and notarizing, one of:
#   - App Store Connect API key (CI; Admin access, the TestFlight key): ASC_KEY_PATH (the .p8),
#     ASC_KEY_ID, ASC_ISSUER_ID. Xcode signs with Developer ID through cloud-managed signing, or
#     with a Developer ID certificate found in the keychain; notarytool uses the same key.
#   - On a Mac, without those: Xcode's signed-in account, a "Developer ID Application"
#     certificate of team XS9T33P62D in the keychain, and a notarytool profile
#     (xcrun notarytool store-credentials writeopia-notary --apple-id … --team-id XS9T33P62D).
# The DMG is signed and notarized only when a Developer ID Application certificate is in the
# keychain; without it the app inside is notarized and stapled, and the DMG is left unsigned.
#
# Sparkle: SPARKLE_PUBLIC_ED_KEY (required, `generate_keys -p`), and the private key either in the
# login keychain (generate_keys) or in the file SPARKLE_PRIVATE_KEY_FILE (CI, `generate_keys -x`).
#
# Environment: NOTARY_PROFILE (default writeopia-notary), PUBLISH=1 to upload the DMG and the
# appcast (needs gcloud signed in with write access to the buckets below).
#
# The Homebrew cask (Writeopia/homebrew-tap) follows the appcast by itself: its own workflow
# reads it and bumps the cask.
#
# Where it goes, like the .deb of the desktop app (Writeopia's publish-apt.yml):
#   gs://writeopia-apps-download2/mac/                 the canonical copy, every DMG kept
#   gs://writeopia-landing-page/apps-download/mac/     served as https://writeopia.io/apps-download/mac/
# The app reads its updates from https://writeopia.io/apps-download/mac/appcast.xml (SUFeedURL):
# never change that address, every installed copy has it.
#
# Also writeopia.io/apps-download/mac/Writeopia.dmg: a copy of the last release, replaced each time,
# which the landing page's download button links to.
#
# Out: build/direct/out/Writeopia-<version>.dmg and appcast.xml.
# The build number must grow with each release: Sparkle compares CFBundleVersion.

set -euo pipefail

VERSION="${1:?usage: release-mac-direct.sh <version> <build>}"
BUILD="${2:?usage: release-mac-direct.sh <version> <build>}"
: "${SPARKLE_PUBLIC_ED_KEY:?set SPARKLE_PUBLIC_ED_KEY to the public key of generate_keys -p}"
NOTARY_PROFILE="${NOTARY_PROFILE:-writeopia-notary}"

# The App Store Connect key, for xcodebuild and notarytool, when it is given.
XCODE_AUTH=()
NOTARY_AUTH=(--keychain-profile "$NOTARY_PROFILE")
if [ -n "${ASC_KEY_PATH:-}" ]; then
  : "${ASC_KEY_ID:?ASC_KEY_ID goes with ASC_KEY_PATH}" "${ASC_ISSUER_ID:?ASC_ISSUER_ID goes with ASC_KEY_PATH}"
  XCODE_AUTH=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  NOTARY_AUTH=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
fi
SPARKLE_KEY_ARGS=()
[ -n "${SPARKLE_PRIVATE_KEY_FILE:-}" ] && SPARKLE_KEY_ARGS=(--ed-key-file "$SPARKLE_PRIVATE_KEY_FILE")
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

# A published DMG is never replaced: the appcast and the Homebrew cask hold its signature and
# its sha256. Checked before building, so a version already online fails at once.
if [ "${PUBLISH:-0}" = "1" ]; then
  for bucket in "$CANONICAL" "$SERVED"; do
    if gcloud storage objects describe "$bucket/Writeopia-$VERSION.dmg" > /dev/null 2>&1; then
      echo "Writeopia-$VERSION.dmg is already in $bucket: release a new version." >&2
      exit 1
    fi
  done
fi

echo "==> Archiving WriteopiaDirect $VERSION ($BUILD)"
xcodebuild archive \
  -project "$ROOT/iosAppNat.xcodeproj" \
  -scheme WriteopiaDirect \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "$DERIVED" \
  -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates \
  ${XCODE_AUTH[@]+"${XCODE_AUTH[@]}"} \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD" \
  SPARKLE_PUBLIC_ED_KEY="$SPARKLE_PUBLIC_ED_KEY"

echo "==> Exporting with Developer ID"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT" \
  -exportOptionsPlist "$ROOT/distribution/ExportOptions-DeveloperID.plist" \
  -allowProvisioningUpdates \
  ${XCODE_AUTH[@]+"${XCODE_AUTH[@]}"}
APP="$EXPORT/Writeopia.app"

# Refuse an app that would never update or sells the wrong way.
[ "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$APP/Contents/Info.plist")" = "$SPARKLE_PUBLIC_ED_KEY" ]
[ -d "$APP/Contents/Frameworks/Sparkle.framework" ]
codesign --verify --deep --strict "$APP"
SIGNATURE="$(codesign -dvv "$APP" 2>&1)"
[[ "$SIGNATURE" == *"Authority=Developer ID Application"* ]] || { echo "The app isn't signed with Developer ID" >&2; exit 1; }

notarize() {
  xcrun notarytool submit "$1" "${NOTARY_AUTH[@]}" --wait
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
if [ -n "$IDENTITY" ]; then
  codesign --sign "$IDENTITY" --timestamp "$DMG"
  notarize "$DMG"
  xcrun stapler staple "$DMG"
else
  # Cloud-managed signing leaves no certificate here. Gatekeeper checks the app, which is
  # notarized and stapled; the DMG only carries it.
  echo "warning: no Developer ID Application certificate in the keychain: the DMG is not signed (the app in it is notarized)" >&2
fi

echo "==> Writing the appcast"
GENERATE_APPCAST="$(find "$DERIVED/SourcePackages/artifacts" -path '*/Sparkle/bin/generate_appcast' -type f | head -1)"
[ -x "$GENERATE_APPCAST" ] || { echo "generate_appcast not found under $DERIVED/SourcePackages/artifacts" >&2; exit 1; }
UPDATES="$WORK/updates"
rm -rf "$UPDATES" && mkdir -p "$UPDATES"
# The feed of the last release, so its entries stay in the new one.
curl -fsSL "${BASE_URL}appcast.xml" -o "$UPDATES/appcast.xml" || rm -f "$UPDATES/appcast.xml"
cp "$DMG" "$UPDATES/"
"$GENERATE_APPCAST" ${SPARKLE_KEY_ARGS[@]+"${SPARKLE_KEY_ARGS[@]}"} --download-url-prefix "$BASE_URL" "$UPDATES"
cp "$UPDATES/appcast.xml" "$OUT/appcast.xml"

SHA256="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo
echo "Built $DMG"
echo "  sha256 $SHA256"
echo "$SHA256" > "$OUT/Writeopia-$VERSION.dmg.sha256"

if [ "${PUBLISH:-0}" = "1" ]; then
  # The DMG first, then the feed: an app never reads an appcast whose DMG isn't there yet.
  echo "==> Uploading"
  for bucket in "$CANONICAL" "$SERVED"; do
    gcloud storage cp --content-type=application/x-apple-diskimage "$DMG" "$bucket/Writeopia-$VERSION.dmg"
  done
  for bucket in "$CANONICAL" "$SERVED"; do
    gcloud storage cp --cache-control=no-cache --content-type=application/xml "$OUT/appcast.xml" "$bucket/appcast.xml"
  done
  gcloud compute url-maps invalidate-cdn-cache "$URL_MAP" --path "/apps-download/mac/appcast.xml" --project writeopia --async
  # The landing page's "Download for Mac" button: always the last release, at one address that
  # never changes. Sparkle and Homebrew use the numbered DMGs, which are never replaced.
  for bucket in "$CANONICAL" "$SERVED"; do
    gcloud storage cp --cache-control=no-cache --content-type=application/x-apple-diskimage "$DMG" "$bucket/Writeopia.dmg"
  done
  gcloud compute url-maps invalidate-cdn-cache "$URL_MAP" --path "/apps-download/mac/Writeopia.dmg" --project writeopia --async
  echo "Online: ${BASE_URL}Writeopia-$VERSION.dmg, ${BASE_URL}Writeopia.dmg and ${BASE_URL}appcast.xml"
else
  echo
  echo "To publish, run again with PUBLISH=1, or upload $DMG then $OUT/appcast.xml to $CANONICAL/ and $SERVED/."
fi
