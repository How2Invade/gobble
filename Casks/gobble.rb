cask "gobble" do
  version "1.0"
  sha256 "b71f54c509f1f3bde357adb5f289fdc60f27240ee0fdfbcd5de8046e81fc6df1"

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
