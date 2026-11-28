#!/bin/bash
# ./scripts/release.sh 1.1
# builds a signed release, packs build/Gobble.dmg, updates appcast.xml and Casks/gobble.rb.
# then: commit those two files, and upload build/Gobble.dmg to a GitHub release called v1.1
set -e
cd "$(dirname "$0")/.."
VERSION="$1"
[ -n "$VERSION" ] || { echo "usage: scripts/release.sh 1.1"; exit 1; }

swift build -c release >/dev/null
BIN=$(find .build/artifacts -type d -name bin -path "*Sparkle*" | head -1)

# the update key lives in your keychain. first run makes one, later runs reuse it
"$BIN/generate_keys" >/dev/null 2>&1 || true
export SPARKLE_KEY=$("$BIN/generate_keys" -p)
export VERSION
./build.sh dmg

DMG=build/Gobble.dmg
SIG=$("$BIN/sign_update" "$DMG")   # sparkle:edSignature="..." length="..."
SHA=$(shasum -a 256 "$DMG" | cut -d' ' -f1)
URL="https://github.com/How2Invade/gobble/releases/download/v$VERSION/Gobble.dmg"

cat > appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Gobble</title>
    <item>
      <title>$VERSION</title>
      <pubDate>$(date -R)</pubDate>
      <sparkle:version>$VERSION</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="$URL" $SIG type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML

sed -i '' -e "s/version \".*\"/version \"$VERSION\"/" -e "s/sha256 \".*\"/sha256 \"$SHA\"/" Casks/gobble.rb

echo
echo "done: $DMG ($VERSION)"
echo "next:"
echo "  git add appcast.xml Casks/gobble.rb && git commit -m \"released $VERSION\" && git push"
echo "  gh release create v$VERSION $DMG --title \"Gobble $VERSION\" --notes \"what changed\""
