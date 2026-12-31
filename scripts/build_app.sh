#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="FlClashRuleManager"
VERSION="${VERSION:-0.2.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
BUNDLE_ID="${BUNDLE_ID:-io.github.flclash-rule-manager}"
UNIVERSAL=0
MAKE_ZIP=0
MAKE_DMG=0

for arg in "$@"; do
    case "$arg" in
        --universal) UNIVERSAL=1 ;;
        --zip) MAKE_ZIP=1 ;;
        --dmg) MAKE_DMG=1 ;;
        -h|--help)
            echo "Usage: $0 [--universal] [--zip] [--dmg]"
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

DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
CLT_SDKS="/Library/Developer/CommandLineTools/SDKs"
if [ -z "${SDKROOT:-}" ] && [[ "$DEV_DIR" != *.app/Contents/Developer ]] && [ -d "$CLT_SDKS" ]; then
    DEFAULT_SDK="$(readlink "$CLT_SDKS/MacOSX.sdk" 2>/dev/null || true)"
    PLUGIN_DIR="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins"
    if [[ "$DEFAULT_SDK" == MacOSX27* ]] && [ ! -f "$PLUGIN_DIR/libSwiftUIMacros.dylib" ]; then
        FALLBACK_SDK="$(ls -d "$CLT_SDKS"/MacOSX26*.sdk 2>/dev/null | sort -V | tail -n 1 || true)"
        if [ -n "$FALLBACK_SDK" ]; then
            export SDKROOT="$FALLBACK_SDK"
            echo "==> CLT lacks SwiftUIMacros for $DEFAULT_SDK; using compatible SDK: $SDKROOT"
        fi
    fi
fi

if [ "$UNIVERSAL" -eq 1 ]; then
    ARCH_LABEL="universal"
    echo "==> Building universal release binary (arm64 + x86_64)..."
    swift build -c release --arch arm64
    ARM_BIN="$(swift build -c release --arch arm64 --show-bin-path)/$APP_NAME"
    cp "$ARM_BIN" "$ROOT_DIR/.build/$APP_NAME-arm64"
    swift build -c release --arch x86_64
    X86_BIN="$(swift build -c release --arch x86_64 --show-bin-path)/$APP_NAME"
    cp "$X86_BIN" "$ROOT_DIR/.build/$APP_NAME-x86_64"
    lipo -create "$ROOT_DIR/.build/$APP_NAME-arm64" "$ROOT_DIR/.build/$APP_NAME-x86_64" -output "$ROOT_DIR/.build/$APP_NAME-universal"
    BINARY_PATH="$ROOT_DIR/.build/$APP_NAME-universal"
else
    ARCH_LABEL="$(uname -m)"
    echo "==> Building release binary ($ARCH_LABEL)..."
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

ARTIFACTS=()
BASE_NAME="${APP_NAME}-v${VERSION}-macos-${ARCH_LABEL}"

if [ "$MAKE_ZIP" -eq 1 ]; then
    ZIP_NAME="${BASE_NAME}.zip"
    ZIP_PATH="$DIST_DIR/$ZIP_NAME"
    echo "==> Packaging $ZIP_PATH..."
    rm -f "$ZIP_PATH"
    ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"
    ARTIFACTS+=("$ZIP_NAME")
fi

if [ "$MAKE_DMG" -eq 1 ]; then
    DMG_NAME="${BASE_NAME}.dmg"
    DMG_PATH="$DIST_DIR/$DMG_NAME"
    STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/${APP_NAME}-dmg.XXXXXX")"
    trap 'rm -rf "$STAGE_DIR"' EXIT
    echo "==> Packaging $DMG_PATH..."
    ditto "$APP_BUNDLE" "$STAGE_DIR/$APP_NAME.app"
    ln -s /Applications "$STAGE_DIR/Applications"
    rm -f "$DMG_PATH"
    /usr/bin/hdiutil create \
        -volname "${APP_NAME} v${VERSION}" \
        -srcfolder "$STAGE_DIR" \
        -ov -format UDZO \
        "$DMG_PATH"
    /usr/bin/hdiutil verify "$DMG_PATH"
    rm -rf "$STAGE_DIR"
    trap - EXIT
    ARTIFACTS+=("$DMG_NAME")
fi

if [ "${#ARTIFACTS[@]}" -gt 0 ]; then
    echo "==> Writing $DIST_DIR/SHA256SUMS.txt..."
    (cd "$DIST_DIR" && shasum -a 256 "${ARTIFACTS[@]}" > SHA256SUMS.txt)
    cat "$DIST_DIR/SHA256SUMS.txt"
fi

echo "==> Done: $APP_BUNDLE"
