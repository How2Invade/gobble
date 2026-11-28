cask "gobble" do
  version "1.0"
  sha256 "b6059de59a719ee405276c1a8b6740caf5c2b7700b4b4eae3180eed83643570b"

  url "https://gobble.meetmangaonkar.me/Gobble.dmg"
  name "Gobble"
  desc "Little guy who eats screenshots: long shots, page shots, PDFs"
  homepage "https://gobble.meetmangaonkar.me"

  auto_updates true
  depends_on macos: ">= :sonoma"

  app "Gobble.app"

  # not notarized yet, so let macOS open it without the "can't be checked" wall
  postflight do
    system_command "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "#{appdir}/Gobble.app"]
  end

  zap trash: [
    "~/Library/Preferences/me.meetmangaonkar.gobble.plist",
    "~/Library/Caches/me.meetmangaonkar.gobble",
  ]
end
