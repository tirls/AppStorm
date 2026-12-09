#!/bin/bash
#
# Prints "<marketing version> <build number>" for the commit being built.
#
# MARKETING_VERSION in Configuration/Version.xcconfig sets major.minor and the
# starting patch. Every commit on main after the one that last changed that
# line adds one to the patch: the commit setting 4.3.0 builds as 4.3.0, the
# next as 4.3.1. Commits are counted along first parents, so a merged pull
# request adds one, not one per commit inside it. To start a new minor or major
# series, edit the line (e.g. 4.4.0); the count restarts from that commit. The
# build number is the first-parent commit count of the whole history.
#
# Needs full history (actions/checkout with fetch-depth: 0). A shallow clone is
# deepened when possible; otherwise the base version is printed unchanged.
#
# Usage: Resources/Scripts/version.sh [srcroot]

set -euo pipefail

SRCROOT=$(cd "${1:-$(dirname "$0")/../..}" && pwd)
VERSION_FILE="Configuration/Version.xcconfig"

cd "$SRCROOT"

base=$(sed -n 's/^MARKETING_VERSION[[:space:]]*=[[:space:]]*\([0-9][0-9.]*\)[[:space:]]*$/\1/p' "$VERSION_FILE" | head -n 1)
if [[ ! "$base" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    echo "[-] MARKETING_VERSION in $VERSION_FILE must be major.minor.patch (got '$base')" >&2
    exit 1
fi
major=${BASH_REMATCH[1]}
minor=${BASH_REMATCH[2]}
patch=${BASH_REMATCH[3]}

if ! git rev-parse --git-dir >/dev/null 2>&1; then
    echo "[!] not a git checkout; using $base" >&2
    echo "$base 0"
    exit 0
fi

if [ "$(git rev-parse --is-shallow-repository)" = "true" ]; then
    git fetch -q --unshallow 2>/dev/null ||
        echo "[!] shallow clone could not be deepened; version may be too low" >&2
fi

anchor=$(git log -1 --first-parent --format=%H -G'^MARKETING_VERSION' -- "$VERSION_FILE" || true)
offset=0
if [ -n "$anchor" ]; then
    offset=$(git rev-list --count --first-parent "$anchor..HEAD")
fi
build=$(git rev-list --count --first-parent HEAD)

echo "$major.$minor.$((patch + offset)) $build"
