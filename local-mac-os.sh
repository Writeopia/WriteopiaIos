#!/bin/sh
# Builds the native Mac app in Release and installs it in /Applications.
# Runs from the checkout this script is in; pass the root of another checkout as the first argument.
# Signed ad hoc, so it needs no Apple account; the project signs Release with the team, for the App Store.
set -eu

ROOT="${1:-$(cd "$(dirname "$0")" && pwd)}"
cd "$ROOT"

xcodebuild -project iosAppNat.xcodeproj -scheme iosAppNat \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath build build \
  CODE_SIGN_IDENTITY=-

cp -R build/Build/Products/Release/Writeopia.app /Applications/
