# Updates

Deskmates updates itself with [Sparkle 2](https://sparkle-project.org) (the only third-party
dependency, pinned in `project.yml`). Users can also download a new DMG or run
`brew upgrade --cask --greedy deskmates`.

## How it works

- The app reads the feed in `SUFeedURL` (`https://llkkenans.github.io/deskmates/appcast.xml`,
  served from `site/` by GitHub Pages) once a day, or when you pick **Check for Updates…** in the
  menu or **Settings › General › Updates › Check Now**.
- Every DMG in the feed carries an **EdDSA** signature. The app only installs it when the signature
  matches `SUPublicEDKey` in `Info.plist`. This needs no Apple Developer ID.
- The private key lives in the login Keychain of the release Mac (account `app.deskmates`) and
  in the `SPARKLE_PRIVATE_KEY` GitHub secret. It is never in the repository.
  **If the private key is lost, existing installs can never update again.** Keep a backup in a
  password manager (`generate_keys --account app.deskmates -x key.txt`, then delete the file).
- An ad-hoc signed app needs `com.apple.security.cs.disable-library-validation`
  (`App/Deskmates.entitlements`) to load `Sparkle.framework` under the hardened runtime.
  `scripts/make_dmg.sh` keeps that entitlement when it re-signs.
- Sparkle can only replace the app in a writable place. Updates are off (with a note in
  Settings) when Deskmates runs from the DMG, from a translocated path, or as a Debug build.
- Sparkle compares `CFBundleVersion`. Releases use the commit count as build number, so each
  release must be built from a later commit.
- Ad-hoc signatures change with every build. The trial date is kept out of the Keychain for
  this reason (see `App/Sources/License/TrialClock.swift`).

## Tested (2026-12-02, macOS 27)

An ad-hoc 0.2.0 (build 2) in /Applications found 0.2.1 (build 3) in a local feed, verified the
signature, installed it and relaunched. No Gatekeeper prompt appeared because a locally built
app carries no quarantine flag. The first real update from GitHub is still to be watched.

## Testing an update locally

```bash
VERSION=0.2.1 BUILD=3 DMG_LAYOUT=0 scripts/make_dmg.sh
B=build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin
SIG=$($B/sign_update --account app.deskmates -p build/Deskmates-0.2.1.dmg)
python3 scripts/update_appcast.py --appcast /tmp/feed/appcast.xml --version 0.2.1 --build 3 \
  --url http://127.0.0.1:8766/Deskmates-0.2.1.dmg \
  --length $(stat -f%z build/Deskmates-0.2.1.dmg) --signature "$SIG"
cp build/Deskmates-0.2.1.dmg /tmp/feed/ && python3 -m http.server 8766 --bind 127.0.0.1 --directory /tmp/feed
defaults write app.deskmates.Deskmates SUFeedURL http://127.0.0.1:8766/appcast.xml  # undo with defaults delete
```

Install an older Release build in /Applications first, then use **Check for Updates…**.
