# Releasing AmpX

GitHub publishes a release by itself when `main` gets a version that has no release yet (`.github/workflows/release.yml`). It builds the DMG, takes the notes from `CHANGELOG.md` and creates the tag.

1. On a branch from `develop`, bump the version (`patch`, `minor` or `major`):
   ```bash
   ./scripts/bump-version.sh minor
   ```
2. Add a `## [<version>] - <date>` section at the top of `CHANGELOG.md`, and its link at the bottom. Write it for the people who use AmpX: what they can do now, not which code changed. See how the release will look with:
   ```bash
   ./scripts/release-notes.sh <version>
   ```
3. Check that `README.md` and `USAGE.md` describe what's new.
4. Run the checks for `main`:
   ```bash
   ./scripts/run-tests.sh
   ./scripts/lint-swift.sh
   ```
5. Merge the branch into `develop`, then open a PR from `develop` into `main`. **Merging it publishes the release.**
6. Watch the **Release** workflow, then download the DMG from the release and open it once.

If the workflow fails, nothing is published. Fix the problem and run it again from the Actions tab, or merge the fix into `main`.

## Build the DMG yourself

```bash
./scripts/create-dmg.sh
```

This makes a release build and writes `release/AmpX-<version>.dmg`. To reuse an existing build, run `SKIP_BUILD=true BUILD_OUTPUT_DIR=/path/to/AmpX.app ./scripts/create-dmg.sh`.

**Don't publish a DMG built on a Mac that has `Config/Local.xcconfig`:** the app would carry rekordbox's database key. The one from GitHub never has it.

## Signing

The DMG is ad-hoc signed and not notarized, so macOS blocks the first launch. [README.md](README.md#install) explains how to open it.

Runtime requires macOS 26.0+ (`MACOSX_DEPLOYMENT_TARGET`). Bundle ID: `com.ampx.macos`.
