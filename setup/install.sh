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
APPS="${FC3_INSTALL_DIR:-/Applications}"   # FC3_INSTALL_DIR: for tests
[[ -w "$APPS" ]] || { APPS="$HOME/Applications"; mkdir -p "$APPS"; }
NEW="$APPS/.FarCry3.new.app"
OLD="$APPS/.FarCry3.old.app"
trap 'rm -rf "$WORK" "$NEW"' EXIT   # after a failure too: the build takes several GB

echo "==> Unpacking the source"
rm -rf "$WORK"
mkdir -p "$WORK"
tar -xf "$HERE/source.tar.xz" -C "$WORK"
export PIP_NO_INDEX=1 PIP_FIND_LINKS="$WORK/wheels"

"$WORK/FarCry3-Recomp/scripts/build.sh" "$GAME"

echo "==> Installing"
# the installed app stays until the new one is complete
rm -rf "$NEW" "$OLD"
ditto "$WORK/FarCry3-Recomp/build/FarCry3.app" "$NEW" ||
    { echo "error: the app could not be copied to $APPS. Check that there is enough free space"; exit 1; }
[[ ! -e "$APPS/FarCry3.app" ]] || mv "$APPS/FarCry3.app" "$OLD"
mv "$NEW" "$APPS/FarCry3.app" || { mv "$OLD" "$APPS/FarCry3.app"; exit 1; }
rm -rf "$OLD"
mkdir -p "$DATA"
printf '%s\n' "$GAME" > "$DATA/game folder.txt"   # read by src/game.c
echo "Installed: $APPS/FarCry3.app"
