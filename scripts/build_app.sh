#!/bin/bash
#
# build_app.sh — Build PianoControl and package it as a macOS .app bundle.
#
# Usage:  bash scripts/build_app.sh
# Output: dist/PianoControl.app  (launch with `open dist/PianoControl.app`)
#
set -euo pipefail

# Resolve the repo root relative to this script (not the caller's cwd).
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="PianoControl"
BUNDLE_ID="local.pianocontrol.app"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$APP_NAME.app"
MACOS_DIR="$APP_DIR/Contents/MacOS"

echo "==> Building $APP_NAME (release)..."
# `-enable-testing` because PianoControlApp/Tests use `@testable import
# PianoControl`; SPM only enables it for debug builds by default.
swift build -c release -Xswiftc -enable-testing

# Swift Build (CLT toolchain) puts products under a custom path; ask the
# manifest rather than hard-coding it.
BIN_PATH="$(swift build -c release --show-bin-path)"
BIN="$BIN_PATH/$APP_NAME"
if [[ ! -x "$BIN" ]]; then
    echo "error: built binary not found at $BIN" >&2
    exit 1
fi

echo "==> Assembling $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"
cp "$BIN" "$MACOS_DIR/$APP_NAME"

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>PX-860 Controller</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

chmod +x "$MACOS_DIR/$APP_NAME"

echo "==> Done."
echo "App bundle: $APP_DIR"
echo "Binary:     $MACOS_DIR/$APP_NAME"
echo "Launch with: open \"$APP_DIR\""