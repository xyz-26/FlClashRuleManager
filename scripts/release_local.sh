#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="FlClashRuleManager"
REPO="${REPO:-xyz-26/FlClashRuleManager}"
GH_BIN="${GH_BIN:-gh}"
UPLOAD=0
TAG=""

for arg in "$@"; do
    case "$arg" in
        --upload) UPLOAD=1 ;;
        -h|--help)
            echo "Usage: $0 <vX.Y.Z> [--upload]"
            echo "Builds universal .app, .dmg, .zip, and SHA256SUMS.txt locally."
            echo "With --upload, creates or updates the GitHub Release via gh CLI."
            echo "Env: REPO=xyz-26/FlClashRuleManager GH_BIN=gh"
            exit 0
            ;;
        v*) TAG="$arg" ;;
        *)
            echo "Unknown argument: $arg (expected tag like v0.0.1 or --upload)" >&2
            exit 1
            ;;
    esac
done

if [ -z "$TAG" ]; then
    echo "Error: missing version tag (example: bash scripts/release_local.sh v0.0.1 --upload)" >&2
    exit 1
fi

VERSION="${TAG#v}"
DIST_DIR="$ROOT_DIR/dist"
BASE_NAME="${APP_NAME}-${TAG}-macos-universal"
DMG_PATH="$DIST_DIR/${BASE_NAME}.dmg"
ZIP_PATH="$DIST_DIR/${BASE_NAME}.zip"
SUM_PATH="$DIST_DIR/SHA256SUMS.txt"

cd "$ROOT_DIR"
VERSION="$VERSION" bash scripts/build_app.sh --universal --zip --dmg

echo "==> Local release artifacts ready:"
ls -lh "$DMG_PATH" "$ZIP_PATH" "$SUM_PATH"

if [ "$UPLOAD" -eq 1 ]; then
    if "$GH_BIN" release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
        echo "==> Updating existing GitHub Release $TAG on $REPO..."
        "$GH_BIN" release upload "$TAG" -R "$REPO" --clobber "$DMG_PATH" "$ZIP_PATH" "$SUM_PATH"
    else
        echo "==> Creating GitHub Release $TAG on $REPO..."
        "$GH_BIN" release create "$TAG" -R "$REPO" \
            "$DMG_PATH" "$ZIP_PATH" "$SUM_PATH" \
            --title "${APP_NAME} ${TAG}" \
            --generate-notes
    fi
else
    echo ""
    echo "To upload to GitHub Releases:"
    echo "  $GH_BIN release create $TAG -R $REPO \"$DMG_PATH\" \"$ZIP_PATH\" \"$SUM_PATH\" --title \"$APP_NAME $TAG\" --generate-notes"
fi
