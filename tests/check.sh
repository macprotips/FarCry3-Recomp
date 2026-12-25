#!/bin/bash
#
# Checks to pass before a release. Needs the built app, and Rosetta for the last one.
#
# Usage: make check
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "FAILED: $*" >&2; exit 1; }

echo "== Saves"
clang -g -Iframework/win32/runtime -Iframework -w tests/saves.c -o "$T/saves"
mkdir "$T/data"
"$T/saves" "$T/data"

echo "== Reinstalling"
# install.sh with a stand-in for the build
mkdir -p "$T/setup" "$T/home" "$T/apps/FarCry3.app" "$T/bin" "$T/source/FarCry3-Recomp/scripts" "$T/source/wheels"
cp setup/install.sh "$T/setup/"
cat > "$T/source/FarCry3-Recomp/scripts/build.sh" <<'EOF'
#!/bin/bash
mkdir -p "$(dirname "$0")/../build/FarCry3.app"
touch "$(dirname "$0")/../build/FarCry3.app/new"
EOF
chmod +x "$T/source/FarCry3-Recomp/scripts/build.sh"
tar -cJf "$T/setup/source.tar.xz" -C "$T/source" FarCry3-Recomp wheels
printf '#!/bin/bash\nmkdir -p "$2"\nexit 1\n' > "$T/bin/ditto"   # a copy that fails halfway
chmod +x "$T/bin/ditto"
touch "$T/apps/FarCry3.app/old"
install() { HOME="$T/home" FC3_INSTALL_DIR="$T/apps" bash "$T/setup/install.sh" "/some/game" > "$T/install.log" 2>&1; }
if PATH="$T/bin:$PATH" install; then fail "a failed copy was reported as installed"; fi
[[ "$(ls -A "$T/apps")" == FarCry3.app && -f "$T/apps/FarCry3.app/old" ]] || fail "a failed copy touched the installed app"
[[ ! -e "$T/home/Library/Caches/farcry3-recomp-setup" ]] || fail "a failed install left its files behind"
install || fail "the install stopped: $(tail -1 "$T/install.log")"
[[ "$(ls -A "$T/apps")" == FarCry3.app && "$(ls "$T/apps/FarCry3.app")" == new ]] || fail "the new app was not installed"

echo "== The app"
APP=build/FarCry3.app
[[ "$(plutil -extract LSMinimumSystemVersion raw "$APP/Contents/Info.plist")" == 14.0 ]] || fail "Info.plist's minimum macOS"
vtool -show-build "$APP/Contents/MacOS/FarCry3" | grep -q "minos 14.0" || fail "the binary's minimum macOS"
PARTS="build/w32 build/host build/game build/dxbc-spirv build/spirv-cross build/sm3msl_lib.o build/libgame.a build/libmodules.a"
[[ "$(find $PARTS -name '*.[ao]' -print0 | xargs -0 otool -l | awk '$1 == "minos" { print $2 }' | sort -u)" == 14.0 ]] ||
    fail "part of the build is for a newer macOS"
codesign --verify --strict "$APP" || fail "the app's signature"

echo "== Rounding, compared with x86"
.venv/bin/python framework/win32/tests/w32_fuzz.py orig.exe --only rounding --trials 200 | tee "$T/rounding.log" | tail -n +2
grep -q "^0 of 24 tests differ" "$T/rounding.log" || fail "conversions round differently"

echo "All checks passed"
