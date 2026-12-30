# Building AmpX

## Requirements

- macOS 26.0+ (run) / 26.4+ recommended for building
- Xcode 26.4+ (`xcode-select --install` for command line tools)
- [uv](https://docs.astral.sh/uv/) and FFmpeg (`brew install ffmpeg`, for the Opus and Ogg Vorbis fixtures) to generate test fixtures

## Build and run

```bash
./build.sh --run        # debug build + launch
./build.sh --release    # release build
./build.sh --clean      # clean first (combine with the flags above)
```

Or open `AmpX.xcodeproj`, pick the **AmpX** scheme and **My Mac**, then press ⌘R.

## rekordbox's database key

Syncing directly with rekordbox needs the key of its encrypted database. It is not in this repository. To build with it, create `Config/Local.xcconfig`, which git ignores:

```
REKORDBOX_DATABASE_KEY = <key>
```

A build without it leaves out **Sync with rekordbox…**, and **Follow rekordbox** can't find any track: tracks' data and ratings go through XML files only. That includes the released DMG. [USAGE.md](USAGE.md#rekordbox) compares the two. Each git worktree needs its own copy of the file.

## Test

```bash
./scripts/run-tests.sh --suite PlaylistManagerTests  # one class, repeat --suite for more
./scripts/run-tests.sh --quick                       # development checks
./scripts/run-tests.sh --integration                 # longer integration and exhaustive checks
./scripts/run-tests.sh --performance                 # benchmarks
./scripts/run-tests.sh                               # full suite before a PR
```

Each command generates fixtures in `Tests/Fixtures/` and runs `xcodebuild test`. Quick runs include a short track recognition check and representative library retries. The full run includes all groups. Tests that need a personal music collection still require their opt-in environment variables.

## Format and lint

```bash
./scripts/format-swift.sh   # SwiftFormat
./scripts/lint-swift.sh     # SwiftLint
```

## UI screenshots

```bash
./scripts/shoot.sh              # build, relaunch, screenshot each window
./scripts/shoot.sh --no-build   # relaunch + screenshot only
```

Images are saved to `/tmp/ampx_shot*.png`.

## Troubleshooting

- **Old app launches:** `build.sh --run` quits running copies first. If Xcode still opens an old build, remove `~/Library/Developer/Xcode/DerivedData/AmpX-*`.
- **Code signing fails:** set Signing to *Sign to Run Locally* in the AmpX target.
