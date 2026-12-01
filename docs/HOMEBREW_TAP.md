# Publishing a Homebrew tap

The official `homebrew/cask` repository no longer accepts apps that fail Gatekeeper
(Deskmates is ad-hoc signed and not notarized). Publish your own tap instead.

## 1. Create the tap repo

Create a public GitHub repository named exactly `homebrew-tap` under your account
(`github.com/llkkenans/homebrew-tap`) with `Casks/deskmates.rb`:

```ruby
cask "deskmates" do
  version "0.1.0"
  sha256 "<sha256 of the DMG>"

  url "https://github.com/llkkenans/deskmates/releases/download/v#{version}/Deskmates-#{version}.dmg"
  name "Deskmates"
  desc "Pixel deskmates for your Claude Code and Codex sessions"
  homepage "https://github.com/llkkenans/deskmates"

  depends_on macos: ">= :sonoma"

  app "Deskmates.app"

  zap trash: [
    "~/Library/Application Support/Deskmates",
    "~/Library/Preferences/app.deskmates.Deskmates.plist",
  ]

  caveats <<~EOS
    Deskmates is not notarized. On first launch open
    System Settings > Privacy & Security and click "Open Anyway".
  EOS
end
```

## 2. Release steps

```bash
make dmg
shasum -a 256 build/Deskmates-0.1.0.dmg
```

1. Create a GitHub release `v0.1.0` in the app repository and upload the DMG.
2. Put the version and sha256 into `Casks/deskmates.rb`, commit and push the tap.
3. Check it: `brew audit --cask --strict llkkenans/tap/deskmates`, then `brew install --cask llkkenans/tap/deskmates`.

## 3. What users run

```bash
brew install --cask llkkenans/tap/deskmates
```

Homebrew 6 asks users to trust a third-party tap before installing from it; they confirm
once for `llkkenans/tap` as Homebrew prompts. Users still need the one-time **Open Anyway** step
from `docs/INSTALL.md`. Do not tell users to strip the quarantine attribute.

## 4. Automation

The release workflow bumps `version` and `sha256` in the tap after every tag when the
`TAP_GITHUB_TOKEN` secret is set. The current cask template is
`packaging/homebrew/deskmates.rb` (it adds `auto_updates true` and a Sparkle `livecheck`,
since the app updates itself). See `docs/RELEASING.md`.
