#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WIN_DIR="$ROOT_DIR/windows"
WEB_DIR="$WIN_DIR/web"
DIST_DIR="$ROOT_DIR/dist"
TAG="${1:-v0.2.0}"
ARCH="${ARCH:-amd64}"
VERSION="${TAG#v}"

mkdir -p "$DIST_DIR"

echo "==> Building embedded Web UI..."
cd "$WEB_DIR"
if [ -f pnpm-lock.yaml ]; then
    pnpm install --frozen-lockfile
else
    pnpm install
fi
pnpm build

echo "==> Running Go unit tests..."
cd "$WIN_DIR"
go test -v ./...

OUT_EXE="$DIST_DIR/FlClashRuleManager.exe"
if [ "$ARCH" = "arm64" ]; then
    OUT_EXE="$DIST_DIR/FlClashRuleManager-arm64.exe"
fi

echo "==> Cross-compiling Windows ($ARCH) single portable executable..."
GOOS=windows GOARCH="$ARCH" CGO_ENABLED=0 go build \
    -trimpath \
    -ldflags "-s -w -H windowsgui -X main.Version=${VERSION}" \
    -o "$OUT_EXE" \
    ./cmd/flclash-rule-manager

ZIP_NAME="FlClashRuleManager-${TAG}-windows-${ARCH}.zip"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"
rm -f "$ZIP_PATH"

echo "==> Packaging $ZIP_NAME..."
(cd "$DIST_DIR" && zip -q -9 "$ZIP_NAME" "$(basename "$OUT_EXE")")

SUM_PATH="$DIST_DIR/SHA256SUMS-windows.txt"
(cd "$DIST_DIR" && shasum -a 256 "$ZIP_NAME" "$(basename "$OUT_EXE")" > "$SUM_PATH")

echo "==> Windows release artifacts ready:"
ls -lh "$OUT_EXE" "$ZIP_PATH" "$SUM_PATH"
file "$OUT_EXE" || true
