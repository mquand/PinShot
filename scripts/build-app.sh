#!/bin/bash
# Build PinShot.app directly with swiftc — no Xcode or SwiftPM required.
# Usage: scripts/build-app.sh [version]
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${1:-}"
if [ -z "$VERSION" ]; then
    VERSION="$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)"
fi
VERSION="${VERSION:-1.0.0}"

BIN_DIR=".build"
APP="build/PinShot.app"

echo "==> Version: $VERSION"
echo "==> swiftc -O universal (arm64 + x86_64, macOS 13+)"
mkdir -p "$BIN_DIR"
# PINSHOT_SDK can override the SDK (e.g. to work around a mismatched CLT).
SDK_FLAGS=()
if [ -n "${PINSHOT_SDK:-}" ]; then
    SDK_FLAGS=(-sdk "$PINSHOT_SDK")
fi
for ARCH in arm64 x86_64; do
    swiftc -O -module-name PinShot \
        ${SDK_FLAGS[@]+"${SDK_FLAGS[@]}"} \
        -target "${ARCH}-apple-macosx13.0" \
        -o "$BIN_DIR/PinShot-${ARCH}" \
        Sources/PinShot/*.swift
done
lipo -create "$BIN_DIR/PinShot-arm64" "$BIN_DIR/PinShot-x86_64" \
    -output "$BIN_DIR/PinShot"

echo "==> Creating bundle $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/PinShot" "$APP/Contents/MacOS/PinShot"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
if ls Resources/*.lproj >/dev/null 2>&1; then
    cp -R Resources/*.lproj "$APP/Contents/Resources/"
fi
chmod +x "$APP/Contents/MacOS/PinShot"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>PinShot</string>
    <key>CFBundleDisplayName</key>
    <string>PinShot</string>
    <key>CFBundleIdentifier</key>
    <string>com.pinshot.app</string>
    <key>CFBundleExecutable</key>
    <string>PinShot</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>PinShot needs Screen Recording permission to capture screenshots into your history.</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing $APP"
# A fixed designated requirement keeps TCC grants (Screen Recording,
# Accessibility) across builds. Without it, ad-hoc signatures are tied to the
# binary hash and macOS forgets the permission after every update.
codesign --force --sign - \
    --identifier com.pinshot.app \
    --requirements '=designated => identifier "com.pinshot.app"' \
    "$APP"
echo "==> Done: $APP"
