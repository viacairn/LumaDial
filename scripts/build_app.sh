#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="LumaDial"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> Building $APP_NAME (release, arm64)..."
cd "$ROOT_DIR"
swift build -c release --arch arm64

BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"
CLI_PATH="$BIN_DIR/lumadial-cli"

echo "==> Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR/zh-Hans.lproj" "$RESOURCES_DIR/en.lproj"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
cp "$CLI_PATH" "$DIST_DIR/lumadial-cli"
ICON_SRC="$ROOT_DIR/Resources/AppIcon.icns"
if [[ ! -f "$ICON_SRC" ]]; then
    echo "ERROR: Missing app icon at $ICON_SRC" >&2
    exit 1
fi
cp "$ICON_SRC" "$RESOURCES_DIR/AppIcon.icns"

cat > "$RESOURCES_DIR/zh-Hans.lproj/InfoPlist.strings" << 'EOF'
"CFBundleDisplayName" = "LumaDial";
"CFBundleName" = "LumaDial";
EOF

cat > "$RESOURCES_DIR/en.lproj/InfoPlist.strings" << 'EOF'
"CFBundleDisplayName" = "LumaDial";
"CFBundleName" = "LumaDial";
EOF

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh-Hans</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>LumaDial</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.lumadial.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>LumaDial</string>
    <key>CFBundleDisplayName</key>
    <string>LumaDial</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.7.2</string>
    <key>CFBundleVersion</key>
    <string>21</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> Ad-hoc code signing $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"
touch "$APP_BUNDLE"

echo "==> Done!"
echo "App bundle: $APP_BUNDLE"
echo "CLI binary: $DIST_DIR/lumadial-cli"
echo "Run with: open \"$APP_BUNDLE\""
