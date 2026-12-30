#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
CLT_FW="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"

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
