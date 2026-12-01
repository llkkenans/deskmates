# Copy to Casks/deskmates.rb in github.com/llkkenans/homebrew-tap.
# The release workflow keeps version and sha256 up to date after that.
cask "deskmates" do
  version "0.1.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/llkkenans/deskmates/releases/download/v#{version}/Deskmates-#{version}.dmg"
  name "Deskmates"
  desc "Pixel deskmates for your Claude Code and Codex sessions"
  homepage "https://llkkenans.github.io/deskmates/"

  livecheck do
    url "https://llkkenans.github.io/deskmates/appcast.xml"
    strategy :sparkle, &:short_version
  end

  # Sparkle updates the app in place; `brew upgrade` skips it unless --greedy.
  auto_updates true
  depends_on macos: ">= :sonoma"

  app "Deskmates.app"

  zap trash: [
    "~/Library/Application Support/Deskmates",
    "~/Library/Caches/app.deskmates.Deskmates",
    "~/Library/HTTPStorages/app.deskmates.Deskmates",
    "~/Library/Preferences/app.deskmates.Deskmates.plist",
  ]

  caveats <<~EOS
    Deskmates is not notarized. On first launch open
    System Settings > Privacy & Security and click "Open Anyway".
  EOS
end
