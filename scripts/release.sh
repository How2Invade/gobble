#!/bin/bash
# ./scripts/release.sh 1.1
# builds a signed release, puts Gobble.dmg and appcast.xml in site/ (the website serves them),
# and updates Casks/gobble.rb. then commit and push, Vercel does the rest.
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
URL="https://gobble.meetmangaonkar.me/Gobble.dmg"
cp "$DMG" site/Gobble.dmg

cat > site/appcast.xml <<XML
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
echo "  git add site Casks && git commit -m \"released $VERSION\" && git push"
