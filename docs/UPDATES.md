# Updates

The MVP has no auto-updater. Users download a new DMG (or run `brew upgrade --cask deskmates`).

## Plan for Sparkle (M8)

- Sparkle 2 with **EdDSA** signed appcasts works without an Apple Developer ID. Keep the
  private EdDSA key out of the repository (CI secret).
- An ad-hoc signed app that loads `Sparkle.framework` needs the entitlement
  `com.apple.security.cs.disable-library-validation` while hardened runtime is on, because
  the framework and the app do not share a Team ID.
- Sparkle can only replace the app when it runs from `/Applications` (a writable location),
  not from the DMG or a translocated path.
- Every update changes the ad-hoc signature, so macOS may ask for "Open Anyway" again, and
  Keychain items would ask for a password. That is why Deskmates keeps its trial date out of
  the Keychain (see `App/Sources/License/TrialClock.swift`).
- Sparkle is a dependency: ask before adding it.
