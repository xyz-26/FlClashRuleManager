#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
CLT_FW="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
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

if [[ "$DEV_DIR" != *.app/Contents/Developer ]] && [ -d "$CLT_FW/Testing.framework" ]; then
    exec swift test --disable-xctest --enable-swift-testing \
        -Xswiftc -F -Xswiftc "$CLT_FW" \
        -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
        -Xlinker -F -Xlinker "$CLT_FW" \
        -Xlinker -rpath -Xlinker "$CLT_FW" \
        "$@"
else
    exec swift test "$@"
fi
