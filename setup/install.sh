#!/bin/bash
#
# Run by Far Cry 3 Setup.app: unpacks the source it carries, builds it and installs the result, offline. The app shows
# "==> " lines as stages and "error: " lines as the reason for a failure.
#
# Usage: install.sh "path/to/Far Cry 3"
set -euo pipefail
GAME="$1"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$HOME/Library/Caches/farcry3-recomp-setup"   # make and pip can't handle spaces
DATA="$HOME/Library/Application Support/farcry3-recomp"

echo "==> Unpacking the source"
rm -rf "$WORK"
mkdir -p "$WORK"
tar -xf "$HERE/source.tar.xz" -C "$WORK"
export PIP_NO_INDEX=1 PIP_FIND_LINKS="$WORK/wheels"

"$WORK/FarCry3-Recomp/scripts/build.sh" "$GAME"

echo "==> Installing"
APPS="${FC3_INSTALL_DIR:-/Applications}"   # FC3_INSTALL_DIR: for tests
[[ -w "$APPS" ]] || { APPS="$HOME/Applications"; mkdir -p "$APPS"; }
rm -rf "$APPS/FarCry3.app"
ditto "$WORK/FarCry3-Recomp/build/FarCry3.app" "$APPS/FarCry3.app"
mkdir -p "$DATA"
printf '%s\n' "$GAME" > "$DATA/game folder.txt"   # read by src/game.c
rm -rf "$WORK"
echo "Installed: $APPS/FarCry3.app"
