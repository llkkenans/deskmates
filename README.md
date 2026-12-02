# Deskmates

A native macOS menu bar app that watches your local AI coding agents (Claude Code and Codex CLI) and turns each running session into a small pixel-art character at a desk in a tiny floating studio. It can also answer agent permission requests. Everything stays on your Mac.

> Status: **M10**: MVP plus recap card, Sparkle updates, release automation, the landing page (`site/`), the notch island, and the black look with mythological figures drawn in glyphs. Releasing: `docs/RELEASING.md`.

## Requirements

- macOS 14 or later, Apple Silicon (Intel builds work, untested)
- Xcode 16 or later (Swift 6)
- XcodeGen: `brew install xcodegen`

No Apple Developer account is needed. Builds are ad-hoc signed ("Sign to Run Locally").

## Build

```bash
make gen     # generate Deskmates.xcodeproj from project.yml
make build   # Debug build into build/DerivedData
make run     # build and launch
make test    # unit tests for DeskmatesCore
make verify-sign  # print the ad-hoc signature of the app and the hook helper
```

## Layout

| Path | What |
| --- | --- |
| `project.yml` | XcodeGen spec, the source of truth for the Xcode project |
| `App/` | `Deskmates.app` (menu bar only, `LSUIElement`) |
| `Hook/` | `deskmates-hook`, the tiny CLI agents call; embedded in `Deskmates.app/Contents/Helpers/` |
| `Packages/DeskmatesCore/` | Shared models, protocol, state machine (Swift package, unit-tested) |
| `scripts/` | Asset generators, DMG builder, appcast updater |
| `site/` | Landing page and Sparkle appcast (GitHub Pages) |
| `packaging/homebrew/` | Cask template for `llkkenans/homebrew-tap` |
| `.github/workflows/` | CI, tag-triggered release, Pages deploy |
| `docs/` | Install, sprite and release notes |

## Safety

Deskmates never auto-approves anything. If the app is not running, the hook helper exits 0 with no output, so your agent falls back to its normal terminal prompt.
