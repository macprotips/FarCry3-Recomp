#!/bin/bash
#
# Builds "Far Cry 3 Setup.app" into build/. It carries everything the build needs: this repository, the framework with the
# submodules it uses, and the Python tools as wheels.
#
# Usage: setup/make-setup.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
APP="$ROOT/build/Far Cry 3 Setup.app"
STAGE="$ROOT/build/setup-stage"
SUBMODULES="dxbc-spirv spirv-cross dxvk"   # as in scripts/build.sh

rm -rf "$STAGE"
mkdir -p "$STAGE/wheels"
# only files git tracks: never build output or the game's files
{
    git -C "$ROOT" ls-files | sed 's|^|FarCry3-Recomp/|'
    git -C "$ROOT/framework" ls-files | sed 's|^|FarCry3-Recomp/framework/|'
    for module in $SUBMODULES; do
        # and the files the framework's patches add
        { git -C "$ROOT/framework/third_party/$module" ls-files --recurse-submodules
          git -C "$ROOT/framework/third_party/$module" ls-files --others; } |
            sed "s|^|FarCry3-Recomp/framework/third_party/$module/|"
    done
} | (cd "$ROOT/.." && while IFS= read -r file; do [[ -f "$file" ]] && echo "$file"; done) > "$STAGE/files.txt"
(cd "$ROOT/.." && tar -cf - -T "$STAGE/files.txt") | (cd "$STAGE" && tar -xf -)
# the same pins as scripts/build.sh
for python in 3.9 3.10 3.11 3.12 3.13 3.14; do
    "$ROOT/.venv/bin/python" -m pip download --quiet --disable-pip-version-check --only-binary=:all: \
        --platform macosx_14_0_arm64 --python-version "$python" --dest "$STAGE/wheels" \
        "capstone==5.0.6" "lief==0.16.7" "meson==1.11.2" "ninja==1.13.2" ||
        echo "note: no wheels for Python $python" >&2
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -parse-as-library \
    "$HERE/Setup.swift" -o "$APP/Contents/MacOS/Setup"
cp "$HERE/install.sh" "$APP/Contents/Resources/"
# neutral ownership: tar records the builder's user name otherwise
(cd "$STAGE" && tar --uid 0 --gid 0 --uname "" --gname "" -cJf "$APP/Contents/Resources/source.tar.xz" \
    FarCry3-Recomp wheels)
rm -rf "$STAGE"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Setup</string>
    <key>CFBundleIdentifier</key><string>com.example.farcry3-recomp.setup</string>
    <key>CFBundleName</key><string>Far Cry 3 Setup</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
codesign --force --sign - "$APP"
echo "$APP"
