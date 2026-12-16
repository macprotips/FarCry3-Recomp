#!/bin/bash
#
# Builds FarCry3 from YOUR copy of the game. Nothing from the game is stored in this repository.
#
# Usage: scripts/build.sh [path/to/Far Cry 3]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
die() { echo "error: $*" >&2; exit 1; }
step() { echo "==> [$1/5] $2"; }

GAME_FILE="bin/farcry3.exe"
# SHA-256 of the files as Steam ships them (build 13146413), the copy this project is tested with
GAME_SHA256="fd3929f19ff825912f73bd0158604823c46ab9c124d18d57b0fab05a51cda9bb  bin/farcry3.exe
71d58a7a4503c5c67dcd6f4b9445b5e7ac34c12043987f4c7285e13f2ed51c9b  bin/FC3.dll
90b0276da6ccecdb8a135bcbd8a9fa83b63272d64616d4a2e60e0a1279ff5c45  bin/binkw32.dll
4f8862d233ce66b95dfae592a3ecb2f6e3ba91447dd90f1b41aa6bca3bdb0642  bin/systemdetection.dll"

# every Steam library (libraryfolders.vdf lists them, other drives included)
find_game() {
    local steam="$HOME/Library/Application Support/Steam" library
    { echo "$steam"; sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' \
        "$steam/steamapps/libraryfolders.vdf" 2>/dev/null; } | while IFS= read -r library; do
        if [[ -f "$library/steamapps/common/Far Cry 3/$GAME_FILE" ]]; then
            echo "$library/steamapps/common/Far Cry 3"
            break
        fi
    done
    return 0   # no libraryfolders.vdf: only the default library
}
GAME="${1:-$(find_game)}"
[[ -n "$GAME" ]] || die "Far Cry 3 was not found in your Steam libraries. Pass its folder (the one with bin/ and data_win32/ in it)"
GAME="${GAME%/}"
[[ "$(basename "$GAME")" == bin && -f "$GAME/farcry3.exe" ]] && GAME="$(dirname "$GAME")"   # given bin/ itself

step 1 "Checking requirements"
for tool in clang make python3 git; do
    command -v "$tool" >/dev/null 2>&1 || die "'$tool' was not found. Install them: xcode-select --install"
done
[[ "$(uname -m)" == "arm64" ]] || die "this build targets Apple Silicon Macs"
[[ -f "$ROOT/framework/win32/win32.mk" ]] || die "Recomp-Framework was not found in framework/ (see README.md)"

step 2 "Verifying your copy of the game"
[[ -f "$GAME/$GAME_FILE" ]] || die "$GAME/$GAME_FILE was not found"
[[ -f "$GAME/data_win32/common.fat" ]] || die "the game data ($GAME/data_win32) is missing. In Steam: Far Cry 3 > Properties > Installed Files > Verify integrity of game files"
for file in bin/FC3.dll bin/binkw32.dll bin/systemdetection.dll; do
    [[ -f "$GAME/$file" ]] || die "$GAME/$file was not found"
done
if ! (cd "$GAME" && echo "$GAME_SHA256" | shasum -a 256 -c --quiet - >/dev/null 2>&1); then
    echo "note: this isn't the Steam release the project is tested with (build 13146413). Building anyway; look for" \
         "WARNING lines below, and mention them if you report a problem."
fi

step 3 "Preparing the tools"
# the framework's submodules the build uses (DXMT's Windows headers, imgui); the others aren't needed. A copy without
# git (the one Far Cry 3 Setup.app carries) has them all already
[[ ! -e "$ROOT/framework/.git" ]] ||
    git -C "$ROOT/framework" submodule update --init --recursive --quiet third_party/dxmt third_party/imgui
[[ -x "$ROOT/.venv/bin/python" ]] || python3 -m venv "$ROOT/.venv"
"$ROOT/.venv/bin/python" -m pip install --quiet --disable-pip-version-check \
    "capstone==5.0.6" "lief==0.16.7" "meson==1.11.2" "ninja==1.13.2" "cmake==4.5.1"
export PATH="$ROOT/.venv/bin:$PATH"

cd "$ROOT"
ln -sf "$GAME/$GAME_FILE" orig.exe
ln -sfn "$GAME/bin" gamebin   # the DLLs translated with the game (MODULES)
step 4 "Translating the game's code to C"
make -s gen PYTHON=.venv/bin/python

step 5 "Compiling and packaging"
make -s -j"$(sysctl -n hw.ncpu)" build PYTHON=.venv/bin/python
make -s package PYTHON=.venv/bin/python
# another graphics choice builds into a folder of its own, which the SDK names in MAKEFLAGS (BUILD=build-<name>)
build_folder=build
for flag in ${MAKEFLAGS:-}; do
    case "$flag" in
    BUILD=*) build_folder="${flag#BUILD=}" ;;
    esac
done
echo "Done: the app is in $build_folder/"
