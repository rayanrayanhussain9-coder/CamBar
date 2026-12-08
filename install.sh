#!/bin/bash
set -euo pipefail

REPO_TARBALL="https://github.com/rayanrayanhussain9-coder/CamBar/archive/refs/heads/main.tar.gz"

if [ "${1:-}" = "--uninstall" ]; then
    pkill -x CamBar 2>/dev/null || true
    rm -rf "/Applications/CamBar.app" "$HOME/Applications/CamBar.app"
    echo "CamBar uninstalled. Saved Polaroid cards remain in ~/Pictures/CamBar."
    exit 0
fi

if [ "$(uname -s)" != "Darwin" ]; then
    echo "Error: CamBar only runs on macOS." >&2
    exit 1
fi

if [ "$(uname -m)" != "arm64" ]; then
    echo "Error: CamBar requires an Apple Silicon Mac (M1-M5, arm64)." >&2
    exit 1
fi

if ! command -v swiftc >/dev/null 2>&1; then
    echo "Error: Xcode Command Line Tools are required to build CamBar." >&2
    echo "Run: xcode-select --install" >&2
    echo "Then re-run this installer." >&2
    exit 1
fi

if [ -w "/Applications" ]; then
    DEST_APP="/Applications/CamBar.app"
else
    mkdir -p "$HOME/Applications"
    DEST_APP="$HOME/Applications/CamBar.app"
fi

TMP_DIR=""
cleanup() {
    if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
        rm -rf "$TMP_DIR"
    fi
}
trap cleanup EXIT

if [ -f "main.swift" ] && [ -f "build.sh" ]; then
    SRC_DIR="$PWD"
else
    echo "Downloading CamBar from GitHub..."
    TMP_DIR="$(mktemp -d)"
    curl -fsSL "$REPO_TARBALL" | tar -xz -C "$TMP_DIR"
    SRC_DIR="$(find "$TMP_DIR" -maxdepth 1 -type d -name 'CamBar-*' | head -n 1)"
    if [ -z "$SRC_DIR" ] || [ ! -f "$SRC_DIR/build.sh" ]; then
        echo "Error: Could not unpack CamBar source archive." >&2
        exit 1
    fi
fi

echo "Building and installing CamBar to $DEST_APP..."
CAMBAR_OUT="$DEST_APP" bash "$SRC_DIR/build.sh"

echo ""
echo "CamBar is ready! Look for the aperture icon in your menu bar."
echo "Saved Polaroid cards: ~/Pictures/CamBar"
