#!/usr/bin/env bash
# Print the GitHub release notes for a version: its section of CHANGELOG.md, then how to install it.
# Usage: ./scripts/release-notes.sh <version>
set -euo pipefail

VERSION="${1:?Usage: $0 <version>}"
CHANGELOG="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/CHANGELOG.md"

section="$(awk -v heading="## [${VERSION}]" '
    index($0, "## [") == 1 { inside = index($0, heading) == 1; next }
    /^\[[0-9.]+\]: / { inside = 0 }
    inside
' "$CHANGELOG")"

if [[ -z "${section//[[:space:]]/}" ]]; then
    echo "CHANGELOG.md has no section for ${VERSION}" >&2
    exit 1
fi

cat <<EOF
${section}

### Install

1. Open \`AmpX-${VERSION}.dmg\` and drag AmpX to Applications.
2. The first time, macOS blocks it because AmpX isn't notarized. Click **Done**, then open **System Settings → Privacy & Security** and click **Open Anyway**.

Requires **macOS 26.0 or later**, on Apple Silicon or Intel.
EOF

link="$(awk -v label="[${VERSION}]: " 'index($0, label) == 1 { print substr($0, length(label) + 1) }' "$CHANGELOG")"
if [[ -n "$link" ]]; then
    printf '\n**All changes:** %s\n' "$link"
fi
