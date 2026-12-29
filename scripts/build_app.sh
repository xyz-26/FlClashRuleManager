#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="FlClashRuleManager"
VERSION="${VERSION:-0.0.1}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
BUNDLE_ID="${BUNDLE_ID:-io.github.flclash-rule-manager}"
UNIVERSAL=0

for arg in "$@"; do
    case "$arg" in
        --universal) UNIVERSAL=1 ;;
        -h|--help)
            echo "Usage: $0 [--universal]"
            echo "Env: VERSION=0.0.1 BUILD_NUMBER=1 BUNDLE_ID=io.github.flclash-rule-manager"
            exit 0
            ;;
        *)
            echo "Unknown argument: $arg" >&2
            exit 1
            ;;
    esac
done

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"

cd "$ROOT_DIR"

if [ "$UNIVERSAL" -eq 1 ]; then
    echo "==> Building universal release binary (arm64 + x86_64)..."
    swift build -c release --arch arm64
    swift build -c release --arch x86_64
    ARM_BIN="$(swift build -c release --arch arm64 --show-bin-path)/$APP_NAME"
    X86_BIN="$(swift build -c release --arch x86_64 --show-bin-path)/$APP_NAME"
    lipo -create "$ARM_BIN" "$X86_BIN" -output "$ROOT_DIR/.build/$APP_NAME-universal"
    BINARY_PATH="$ROOT_DIR/.build/$APP_NAME-universal"
else
    echo "==> Building release binary (host arch)..."
    swift build -c release
    BINARY_PATH="$ROOT_DIR/.build/release/$APP_NAME"
fi

ICON_SRC="$ROOT_DIR/Resources/AppIcon.icns"
if [ ! -f "$ICON_SRC" ] || [ "$ROOT_DIR/scripts/generate_icon.swift" -nt "$ICON_SRC" ]; then
    echo "==> Generating AppIcon.icns..."
    swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICON_SRC"
fi

echo "==> Assembling $APP_BUNDLE (v$VERSION)..."
rm -rf "$APP_BUNDLE"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

cp "$BINARY_PATH" "$CONTENTS/MacOS/$APP_NAME"
chmod +x "$CONTENTS/MacOS/$APP_NAME"
cp "$ICON_SRC" "$CONTENTS/Resources/AppIcon.icns"

cat > "$CONTENTS/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>FlClash 规则管理器</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing app bundle..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Done: $APP_BUNDLE"
