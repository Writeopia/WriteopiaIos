# The cask of the native Mac app published outside the App Store, in the tap
# Writeopia/homebrew-tap (Casks/writeopia.rb). It takes the place of the cask of the Compose
# desktop app. `HOMEBREW_TAP=<checkout> scripts/release-mac-direct.sh …` copies this file there
# the first time, then sets version and sha256 at each release.
#
#   brew install --cask writeopia/tap/writeopia
#
# auto_updates: Sparkle updates the app itself, so a plain `brew upgrade` leaves it alone
# (`brew upgrade --greedy` or naming the cask still upgrades it).
cask "writeopia" do
  version "1.0"
  sha256 "REPLACE_WITH_THE_SHA256_OF_THE_DMG"

  url "https://writeopia.io/apps-download/mac/Writeopia-#{version}.dmg"
  name "Writeopia"
  desc "Offline-first text editor with AI, documents synced across devices"
  homepage "https://writeopia.io/"

  livecheck do
    url "https://writeopia.io/apps-download/mac/appcast.xml"
    strategy :sparkle, &:short_version
  end

  auto_updates true
  depends_on macos: ">= :tahoe"

  app "Writeopia.app"

  # The App Store build has the same bundle id and the same container, so zap removes the
  # documents of both. The last line is what the Compose desktop app, which this cask installed
  # before, left behind.
  zap trash: [
    "~/Library/Application Scripts/io.writeopia.WriteopiaNative",
    "~/Library/Containers/io.writeopia.WriteopiaNative",
    "~/Library/Preferences/io.writeopia.notesApp.plist",
  ]
end
