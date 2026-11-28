cask "gobble" do
  version "1.0"
  sha256 "1e9464526224c6934df4693a66d85e096f2c7d7ee09bbf5ed3f2d3675f4c46cd"

  url "https://github.com/How2Invade/gobble/releases/download/v#{version}/Gobble.dmg"
  name "Gobble"
  desc "Little guy who eats screenshots: long shots, page shots, PDFs"
  homepage "https://github.com/How2Invade/gobble"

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
