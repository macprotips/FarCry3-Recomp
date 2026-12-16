#!/bin/bash
#
# What Far Cry 3 Setup.app runs: unpacks the source it carries, builds the port from the player's game
# (scripts/build.sh) and installs it. Nothing is downloaded. Each "==> " line is a stage the app shows; "error: " lines
# are what it reports when something fails.
#
# Usage: install.sh "path/to/Far Cry 3"
set -euo pipefail
GAME="$1"
HERE="$(cd "$(dirname "$0")" && pwd)"   # the app's Resources: source.tar.xz (setup/make-setup.sh)
WORK="$HOME/Library/Caches/farcry3-recomp-setup"   # no spaces: make and pip split paths on them
DATA="$HOME/Library/Application Support/farcry3-recomp"   # the game's own folder (rt_data_dir)

echo "==> Unpacking the source"
rm -rf "$WORK"
mkdir -p "$WORK"
tar -xf "$HERE/source.tar.xz" -C "$WORK"
# build.sh's Python tools come from the wheels unpacked with the source, not from the internet
export PIP_NO_INDEX=1 PIP_FIND_LINKS="$WORK/wheels"

"$WORK/FarCry3-Recomp/scripts/build.sh" "$GAME"

echo "==> Installing"
APPS="${FC3_INSTALL_DIR:-/Applications}"   # FC3_INSTALL_DIR: tests install elsewhere
[[ -w "$APPS" ]] || { APPS="$HOME/Applications"; mkdir -p "$APPS"; }
rm -rf "$APPS/FarCry3.app"
ditto "$WORK/FarCry3-Recomp/build/FarCry3.app" "$APPS/FarCry3.app"
mkdir -p "$DATA"
printf '%s\n' "$GAME" > "$DATA/game folder.txt"   # so the game doesn't ask for it (src/game.c take_saved_dir)
rm -rf "$WORK"   # ~6 GB of build files; running setup again unpacks and builds afresh
echo "Installed: $APPS/FarCry3.app"
