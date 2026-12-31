# The cask of the Mac app published outside the App Store, for the tap Writeopia/homebrew-tap
# (copy it to Casks/writeopia.rb there). `scripts/release-mac-direct.sh` prints the version and
# sha256 to put here after each release.
#
#   brew install --cask writeopia/tap/writeopia
#
# auto_updates: Sparkle updates the app itself, so `brew upgrade` leaves it alone unless
# `--greedy` is passed.
cask "writeopia" do
  version "1.0"
  sha256 "REPLACE_WITH_THE_SHA256_OF_THE_DMG"

  url "https://github.com/Writeopia/WriteopiaIos/releases/download/mac-v#{version}/Writeopia-#{version}.dmg",
      verified: "github.com/Writeopia/WriteopiaIos/"
  name "Writeopia"
  desc "Offline-first text editor with AI, documents synced across devices"
  homepage "https://writeopia.io/"

  livecheck do
    url :url
    regex(/^mac-v(\d+(?:\.\d+)+)$/i)
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: ">= :tahoe"

  app "Writeopia.app"

  # The App Store build has the same bundle id and the same container: zap removes the documents
  # of both.
  zap trash: [
    "~/Library/Application Scripts/io.writeopia.WriteopiaNative",
    "~/Library/Containers/io.writeopia.WriteopiaNative",
  ]
end
