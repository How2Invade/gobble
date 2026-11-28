#!/bin/bash
# ./build.sh            build Gobble.app into ./build
# ./build.sh install    build, copy to ~/Applications and open it
# ./build.sh test       build and run the checks (stitching, page cuts, exports)
# ./build.sh dmg        build and pack build/Gobble.dmg (drag to Applications)
# set SIGN_ID="Apple Development: you" to sign with a specific certificate
set -e
cd "$(dirname "$0")"

swift build -c release 2>&1 | grep -v "^\[" || true
BIN="$(swift build -c release --show-bin-path)/Gobble"
[ -f "$BIN" ] || { echo "build failed"; exit 1; }

APP="build/Gobble.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Gobble"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/* "$APP/Contents/Resources/"

# Sparkle (updates) lives next to the binary after swift build
mkdir -p "$APP/Contents/Frameworks"
SPARKLE="$(dirname "$BIN")/Sparkle.framework"
[ -d "$SPARKLE" ] || SPARKLE=$(find .build/artifacts -type d -name Sparkle.framework -path "*macos*" | head -1)
cp -R "$SPARKLE" "$APP/Contents/Frameworks/"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Gobble" 2>/dev/null || true

# release builds: version and update key come from scripts/release.sh
PLIST="$APP/Contents/Info.plist"
[ -n "$VERSION" ] && /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $VERSION" "$PLIST"
[ -n "$SPARKLE_KEY" ] && /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $SPARKLE_KEY" "$PLIST"

# a real signing identity lets macOS remember permissions between builds
if [ -z "$SIGN_ID" ]; then
  SIGN_ID=$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -oE '"(Apple Development|Developer ID Application)[^"]*"' | tr -d '"')
fi
codesign --force --deep --sign "${SIGN_ID:--}" "$APP" >/dev/null 2>&1
echo "built $APP (signed: ${SIGN_ID:-ad-hoc, permissions reset every build})"

case "$1" in
  test)
    rm -rf build/test
    "$APP/Contents/MacOS/Gobble" --selftest "$PWD/build/test" 2>&1 | grep -v "^20[0-9][0-9]-"
    ! grep -q "✗" build/test/report.txt
    ;;
  install|run)
    pkill -x Gobble 2>/dev/null || true
    sleep 0.5
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/Gobble.app"
    cp -R "$APP" "$HOME/Applications/Gobble.app"
    open "$HOME/Applications/Gobble.app"
    ;;
  dmg)
    # a window with Gobble and an Applications shortcut to drag him into
    rm -rf build/dmg build/Gobble.dmg
    mkdir -p build/dmg
    cp -R "$APP" build/dmg/
    ln -s /Applications build/dmg/Applications
    hdiutil create -volname Gobble -srcfolder build/dmg -ov -format UDZO build/Gobble.dmg >/dev/null
    rm -rf build/dmg
    echo "packed build/Gobble.dmg ($(du -h build/Gobble.dmg | cut -f1))"
    ;;
esac
