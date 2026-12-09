#!/bin/zsh
# Builds "TB Tool.app" in this folder — a universal (Apple silicon + Intel), ad-hoc-signed
# macOS app bundle. Put the app anywhere: in Applications, or in a client's folder, where it
# opens the trial balance JSON that sits beside it.
set -euo pipefail
cd "$(dirname "$0")"

echo "▸ Running tests…"
swift test 2>&1 | grep -E "Executed|error|failed" || true

echo "▸ Building universal release binaries…"
swift build -c release --arch arm64 --arch x86_64 2>&1 | grep -vE "^\[|x86_64 architecture is deprecated" || true

APP="TB Tool.app"
PRODUCTS="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path 2>/dev/null)"

echo "▸ Assembling ${APP}…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$PRODUCTS/TBTool" "$APP/Contents/MacOS/TBTool"
cp "$PRODUCTS/tbcli" "$APP/Contents/MacOS/tbcli"
# The MCP server Claude talks to (see claude/README.md). It goes in Helpers, not MacOS: the Mac
# takes a program in MacOS for the app itself, so each time Claude started the server TB Tool
# bounced in the Dock as if it were opening.
cp "$PRODUCTS/tbmcp" "$APP/Contents/Helpers/tbmcp"
# The skill that goes with it, for Tools ▸ Install for Claude Code and Save as ZIP.
mkdir -p "$APP/Contents/Resources/claude"
cp -R claude/tb-tool "$APP/Contents/Resources/claude/tb-tool"
# The manual, shown in the app's Help window, with its pictures.
mkdir -p "$APP/Contents/Resources/manual"
cp docs/MANUAL.md "$APP/Contents/Resources/manual/MANUAL.md"
cp -R docs/images "$APP/Contents/Resources/manual/images"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$APP/Contents/Info.plist"
echo -n "APPL????" > "$APP/Contents/PkgInfo"

echo "▸ Signing (ad-hoc)…"
codesign --force --deep --sign - --timestamp=none "$APP"

echo "▸ Verifying…"
codesign --verify --deep --verbose=2 "$APP"
echo "✅ Done: $APP"
