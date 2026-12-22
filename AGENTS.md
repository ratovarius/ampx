# AmpX

Modern macOS music player with Winamp's UX spirit — compact floating window, playlist, EQ,
visualizer — plus lossless audio, modern codecs, and a native macOS feel.

## Start here

IMPORTANT: before you plan, build or change anything in the product, or answer questions about it, read each of these files in full:

1. `docs/CODE_STANDARDS.md`: how to write the code
2. `docs/PROCESS.md`: how to plan, build and check the work
3. `docs/BRAND.md`: the look
4. `docs/TECH_STACK.md`: the tech choices. This file should be updated each time we choose some technology in the project

---

Branches, checks, hooks and commit rules live in `docs/PROCESS.md`.

---

## Commands

```bash
./build.sh --run                # debug build + launch (log: /tmp/ampx_build.log)
./scripts/run-tests.sh          # fixtures + suite, quiet (log: /tmp/ampx_tests.log)
./scripts/shoot.sh --no-build   # relaunch + screenshot → /tmp/ampx_shot<n>.png
cd scripts && uv sync           # all Python runs via uv
```

`shoot.sh` captures by window ID, so occluded windows work — no focus fighting. Each PNG
costs ~1.5k tokens and each open module is its own window, so add `--index <n>` to grab only what changed.

---

- NEVER add `Co-Authored-By:` to commits, PRs, or comments.
