#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export HOME="$ROOT/.home"
export TMPDIR="$ROOT/.tmp"
export CLANG_MODULE_CACHE_PATH="$ROOT/.cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$ROOT/.cache/swiftpm"
export XDG_CACHE_HOME="$ROOT/.cache"

mkdir -p "$HOME" "$TMPDIR" "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_MODULECACHE_OVERRIDE"

swift build --disable-sandbox "$@"

APP="$ROOT/dist/PuTTYMac.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/.build/debug/PuTTYMac" "$APP/Contents/MacOS/PuTTYMac"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Sources/PuTTYMac/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp -R "$ROOT/.build/debug/PuTTYMac_PuTTYMac.bundle" "$APP/Contents/Resources/PuTTYMac_PuTTYMac.bundle"
chmod 755 "$APP/Contents/MacOS/PuTTYMac" "$APP/Contents/Resources/PuTTYMac_PuTTYMac.bundle/Contents/Resources/puttygen"

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
echo "$APP"
