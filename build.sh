#!/bin/bash
# builds Gobble.app into ./build
# usage: ./build.sh            (release)
#        ./build.sh run        (build + open)
#        SIGN_ID="Apple Development: you" ./build.sh   (sign with your cert)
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

# pick a real signing identity if there is one, so macOS remembers permissions between builds
if [ -z "$SIGN_ID" ]; then
  SIGN_ID=$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -oE '"(Apple Development|Developer ID Application)[^"]*"' | tr -d '"')
fi
codesign --force --deep --sign "${SIGN_ID:--}" "$APP" >/dev/null 2>&1
echo "built $APP (signed with: ${SIGN_ID:-ad-hoc})"

if [ "$1" = "run" ] && [ -f .dev/selftest ]; then
  # dev only: check stitching + exports and render every screen to .dev/selftest-out
  rm -rf .dev/selftest-out
  "$APP/Contents/MacOS/Gobble" --selftest "$PWD/.dev/selftest-out" 2>&1 | grep -v "^20[0-9][0-9]-"
  exit 0
fi

if [ "$1" = "run" ] || [ "$1" = "install" ]; then
  pkill -x Gobble 2>/dev/null || true
  sleep 0.5
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/Gobble.app"
  cp -R "$APP" "$HOME/Applications/Gobble.app"
  open "$HOME/Applications/Gobble.app"
  sleep 4
  if pgrep -x Gobble >/dev/null; then
    echo "Gobble is running (pid $(pgrep -x Gobble))"
  else
    echo "Gobble is NOT running"
    crash=$(ls -t "$HOME/Library/Logs/DiagnosticReports"/Gobble* 2>/dev/null | head -1)
    [ -n "$crash" ] && { echo "crash report: $crash"; head -c 6000 "$crash"; }
  fi
  log show --last 20s --style compact --predicate 'process == "Gobble"' 2>/dev/null | tail -30
fi
