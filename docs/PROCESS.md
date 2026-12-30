# Process

- Python: ruff (lint and format), pyright, and pytest with 80% coverage
- TypeScript: ESLint, Prettier, tsc, and vitest with 80% coverage
- Swift: SwiftLint, SwiftFormat, the Swift 6 compiler with complete strict concurrency, and XCTest with 80% coverage (`xcodebuild test -enableCodeCoverage YES`)

Swift tools come from Homebrew: `brew install swiftlint swiftformat`. Their configs are `.swiftlint.yml` and `.swiftformat`.

The pre-commit hook runs the format, lint, type and unit test checks on every commit.

## Branches

- Flow: `feature/*` → `develop` → `main`. Branch from `develop`.
- Changes land through a PR. `gh` resolves to the upstream fork parent: pass `-R ratovarius/ampx`.

## Checks

Swift build, tests and lint run locally. `.github/workflows/quality.yml` only runs ShellCheck, Ruff and actionlint on PRs into `main`.

- While working, run `./scripts/run-tests.sh --suite <Suite>` for the code you changed. Repeat `--suite` for multiple classes.
- Use `./scripts/run-tests.sh --quick` for broader development checks. Run `--integration` for longer playback, recognition, database and exhaustive tests, or `--performance` for benchmarks.
- Before opening or updating a PR, run the full suite once: `./scripts/run-tests.sh` (quiet; prints only failures).
- Into `main`, also run `./scripts/lint-swift.sh` (SwiftLint and SwiftFormat).
- Python: `uv run ruff check .` and `uv run ruff format --check .` in `scripts/`.

Swift formatting is automatic via a `PostToolUse` hook (`scripts/hooks/format-edited-swift.sh`). Never run `swiftformat` or fix formatting by hand.

## Rules

- Outside a plan, commit each change once you have checked it.
- Never use `git commit --no-verify`.
- Never lower a threshold, turn off a rule or exclude a file to get a green run. If a rule looks wrong, stop and ask.
- NEVER add `Co-Authored-By:` to commits, PRs, or comments.
- Push only when asked.
- Plans, specs and notes in `docs/superpowers/` stay on your Mac. Git ignores the folder: never add it with `git add -f`, and don't link to it from other docs.
