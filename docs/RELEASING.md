# Releasing

Pushing a tag such as `v0.2.0` runs `.github/workflows/release.yml` on a macOS runner:

1. builds a universal, ad-hoc signed DMG with `scripts/make_dmg.sh` (version from the tag,
   build number = commit count),
2. signs it for Sparkle with `SPARKLE_PRIVATE_KEY`,
3. creates the GitHub release with the DMG and generated notes,
4. adds the release to `site/appcast.xml` on `main` and redeploys the site (`pages.yml`),
5. bumps `Casks/deskmates.rb` in `llkkenans/homebrew-tap` when `TAP_GITHUB_TOKEN` is set.

`ci.yml` runs the core tests and a Debug build on every push to `main` and on pull requests.

## One-time setup

1. **App repository**: create `github.com/llkkenans/deskmates` (public, so releases and Pages
   are free) and push `main`.
2. **Pages**: repository Settings › Pages › Source: **GitHub Actions**. Then run the *Site*
   workflow once (Actions › Site › Run workflow). The landing page appears at
   `https://llkkenans.github.io/deskmates/`, and the empty appcast next to it.
3. **Sparkle key secret**: on the Mac that holds the key,
   ```bash
   B=build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin
   $B/generate_keys --account app.deskmates -x /tmp/sparkle-key.txt
   gh secret set SPARKLE_PRIVATE_KEY --repo llkkenans/deskmates < /tmp/sparkle-key.txt
   rm /tmp/sparkle-key.txt
   ```
   The public key in `project.yml` (`SUPublicEDKey`) must match. `generate_keys --account
   app.deskmates -p` prints it.
4. **Homebrew tap**: create `github.com/llkkenans/homebrew-tap` and add
   `packaging/homebrew/deskmates.rb` as `Casks/deskmates.rb`. Then create a fine-grained
   personal access token with *Contents: read and write* on that repository only, and save it:
   `gh secret set TAP_GITHUB_TOKEN --repo llkkenans/deskmates`.
   Without the token the release still works; the workflow prints a warning and the cask
   is bumped by hand (`docs/HOMEBREW_TAP.md`).

## Each release

```bash
git tag v0.2.0
git push origin v0.2.0
```

Watch the *Release* run in the Actions tab. Afterwards check:

- the release page has `Deskmates-0.2.0.dmg`,
- `https://llkkenans.github.io/deskmates/appcast.xml` lists 0.2.0,
- `brew update && brew info --cask llkkenans/tap/deskmates` shows 0.2.0,
- an installed older version finds the update with **Check for Updates…**.

A failed run can be re-run: the release upload uses `--clobber`, and the appcast replaces an
item with the same build number.

## Notes

- The runner image is `macos-26`. If GitHub retires it, change `runs-on` in the workflows.
- The DMG built in CI has no Finder background (`DMG_LAYOUT=0`): Finder scripting needs a
  permission the runner cannot grant. The DMG works the same.
