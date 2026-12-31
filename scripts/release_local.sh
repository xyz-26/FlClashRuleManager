#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="FlClashRuleManager"
REPO="${REPO:-xyz-26/FlClashRuleManager}"
GH_BIN="${GH_BIN:-gh}"
UPLOAD=0
PLATFORM="all"
TAG=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --upload)
            UPLOAD=1
            shift
            ;;
        --platform)
            if [ "$#" -lt 2 ]; then
                echo "Error: --platform requires one of: all, macos, windows" >&2
                exit 1
            fi
            PLATFORM="$2"
            shift 2
            ;;
        --platform=*)
            PLATFORM="${1#--platform=}"
            shift
            ;;
        --macos-only)
            PLATFORM="macos"
            shift
            ;;
        --windows-only)
            PLATFORM="windows"
            shift
            ;;
        -h|--help)
            echo "Usage: $0 <vX.Y.Z> [--platform all|macos|windows] [--macos-only|--windows-only] [--upload]"
            echo "Builds macOS universal (.app/.dmg/.zip) and/or Windows (amd64 .exe/.zip) artifacts plus SHA256SUMS.txt locally."
            echo "Defaults to --platform all (both macOS and Windows)."
            echo "With --upload, creates or updates the GitHub Release via gh CLI."
            echo "Env: REPO=xyz-26/FlClashRuleManager GH_BIN=gh"
            exit 0
            ;;
        v*)
            TAG="$1"
            shift
            ;;
        *)
            echo "Unknown argument: $1 (expected tag like v0.2.0, --platform all|macos|windows, or --upload)" >&2
            exit 1
            ;;
    esac
done

case "$PLATFORM" in
    all|macos|windows) ;;
    *)
        echo "Error: invalid --platform '$PLATFORM' (expected: all, macos, windows)" >&2
        exit 1
        ;;
esac

if [ -z "$TAG" ]; then
    echo "Error: missing version tag (example: bash scripts/release_local.sh v0.2.0 --upload)" >&2
    exit 1
fi

VERSION="${TAG#v}"
DIST_DIR="$ROOT_DIR/dist"
SUM_PATH="$DIST_DIR/SHA256SUMS.txt"
ASSETS=()

cd "$ROOT_DIR"
mkdir -p "$DIST_DIR"

if [ "$PLATFORM" = "all" ] || [ "$PLATFORM" = "macos" ]; then
    echo "==> Building macOS release artifacts ($TAG)..."
    VERSION="$VERSION" bash scripts/build_app.sh --universal --zip --dmg
    ASSETS+=(
        "${APP_NAME}-${TAG}-macos-universal.dmg"
        "${APP_NAME}-${TAG}-macos-universal.zip"
    )
fi

if [ "$PLATFORM" = "all" ] || [ "$PLATFORM" = "windows" ]; then
    echo "==> Building Windows release artifacts ($TAG)..."
    bash scripts/build_windows.sh "$TAG"
    ASSETS+=(
        "${APP_NAME}-${TAG}-windows-amd64.zip"
    )
fi

echo "==> Writing unified $SUM_PATH..."
(cd "$DIST_DIR" && shasum -a 256 "${ASSETS[@]}" > SHA256SUMS.txt)
cat "$SUM_PATH"

UPLOAD_PATHS=()
for name in "${ASSETS[@]}"; do
    UPLOAD_PATHS+=("$DIST_DIR/$name")
done
UPLOAD_PATHS+=("$SUM_PATH")

echo "==> Local release artifacts ready (platform=$PLATFORM):"
ls -lh "${UPLOAD_PATHS[@]}"

if [ "$UPLOAD" -eq 1 ]; then
    if "$GH_BIN" release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
        echo "==> Updating existing GitHub Release $TAG on $REPO..."
        "$GH_BIN" release upload "$TAG" -R "$REPO" --clobber "${UPLOAD_PATHS[@]}"
    else
        echo "==> Creating GitHub Release $TAG on $REPO..."
        "$GH_BIN" release create "$TAG" -R "$REPO" \
            "${UPLOAD_PATHS[@]}" \
            --title "${APP_NAME} ${TAG}" \
            --generate-notes
    fi
else
    echo ""
    echo "To upload to GitHub Releases:"
    echo "  $GH_BIN release create $TAG -R $REPO ${UPLOAD_PATHS[*]} --title \"$APP_NAME $TAG\" --generate-notes"
fi
