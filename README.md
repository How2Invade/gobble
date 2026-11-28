<p align="center">
  <img src="Resources/icon.png" width="128" alt="Gobble">
</p>

<h1 align="center">Gobble</h1>

<p align="center"><b>a little guy who lives on your Mac and eats screenshots.</b><br>
snap anything · scroll whole pages into one picture · turn it all into PDFs</p>

<p align="center">
  <a href="https://github.com/How2Invade/gobble/releases/latest/download/Gobble.dmg"><img src="https://img.shields.io/badge/download-Gobble.dmg-ffe35c?style=for-the-badge&labelColor=29261f" alt="Download Gobble.dmg"></a>
  <a href="#install"><img src="https://img.shields.io/badge/brew-install-f7f2ea?style=for-the-badge&labelColor=29261f" alt="brew install"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-f7f2ea?style=for-the-badge&labelColor=29261f" alt="macOS 14+">
  <a href="https://gobble.meetmangaonkar.me"><img src="https://img.shields.io/badge/website-gobble.meetmangaonkar.me-f7f2ea?style=for-the-badge&labelColor=29261f" alt="website"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-f7f2ea?style=for-the-badge&labelColor=29261f" alt="MIT"></a>
</p>

<p align="center">
  <img src="docs/demo.gif" width="760" alt="double tap option, Gobble pops up, snap, long shot, feed him files">
</p>

---

Double tap <kbd>⌥ option</kbd> anywhere and he pops up. Click his face and you get a dial:

| | |
| --- | --- |
| **snap** | drag over anything, or just click a window. Space grabs the whole screen. |
| **long shot** | pick the part that scrolls. He scrolls it for you and stitches everything into one tall picture. Sticky headers, footers and sidebars show up once. |
| **page shot** | the same, but you get a proper PDF with page 1, page 2, page 3, cut in the gaps between lines so text never gets sliced. |
| **my belly** | drop pictures or PDFs on his face (or pick them in Finder and call him). Reorder, then get one PDF, PNG or Word doc. |
| **sketchbook** | everything you've taken, grouped by day. Search finds words *inside* your shots. |
| **settings** | your keys, page sizes, shortcuts, where shots go. |

Or skip him: <kbd>⌥⇧1</kbd> snap, <kbd>⌥⇧2</kbd> long shot, <kbd>⌥⇧3</kbd> page shot. Set your own in settings.

<p align="center"><img src="docs/dial.jpg" width="49%" alt="the dial"> <img src="docs/long-shot.jpg" width="49%" alt="a long shot while it scrolls"></p>

## More things he does

- **mark it up**: arrows, boxes and highlighter in the same doodle style. Saves a marked copy, your original stays as is.
- **pin it**: stick any shot on top of everything while you work. Drag it, pinch to resize, double click to close.
- **copy text**: grab the words out of any shot, straight to your clipboard.
- **updates himself**: new versions show up on their own.
- **stays on your Mac**: no account, no cloud, no tracking. Shots are plain files in `~/Pictures/Gobble`.

<p align="center"><img src="docs/sketchbook.jpg" width="49%" alt="the sketchbook"> <img src="docs/mark-up.jpg" width="49%" alt="marking up a shot"></p>

The first time you open him, a quick tour sets up the permissions and shows you around. You can replay it from settings.

<p align="center"><img src="docs/onboarding.jpg" width="70%" alt="the welcome tour"></p>

## Install

**Download:** grab [Gobble.dmg](https://github.com/How2Invade/gobble/releases/latest/download/Gobble.dmg), open it and drag Gobble into Applications.

**Homebrew:**

```sh
brew tap how2invade/gobble https://github.com/How2Invade/gobble
brew install --cask how2invade/gobble/gobble
```

**From source** (needs Xcode or the Swift command line tools):

```sh
git clone https://github.com/How2Invade/gobble && cd gobble && ./build.sh install
```

Needs macOS 14 Sonoma or newer. Works on Apple silicon and Intel.

### If it won't open

Gobble isn't notarized by Apple yet, so the first time macOS may say it can't check him.

1. Open **System Settings → Privacy & Security**
2. Scroll down, you'll see a line about Gobble. Click **Open Anyway**
3. Open Gobble again and confirm

You only do this once. Installing with Homebrew skips it.

### Permissions

The tour asks for three, each one only does what it says:

- **Screen Recording**: so he can see what to capture
- **Accessibility**: so he can scroll pages for you and find the scrolling part
- **Input Monitoring**: so ⌥⇧1 and friends work from any app

## Sketchbook keys

| key | does |
| --- | --- |
| <kbd>space</kbd> | preview, arrows flip through, esc closes |
| arrows | move around (hold <kbd>shift</kbd> to pick more) |
| <kbd>return</kbd> | rename |
| <kbd>⌘O</kbd> / <kbd>⌘↓</kbd> | open |
| <kbd>⌘C</kbd> | copy |
| <kbd>⌘⌫</kbd> | move to Trash |
| <kbd>⌘A</kbd> | pick everything |
| <kbd>⌘F</kbd> | search |

Drag shots straight out to the Trash, Finder, Mail, Slack or onto his face. Drop pictures into the window to add them.

## Tips

- Long shot and page shot work in pretty much anything that scrolls: Safari, Chrome, Notes, Slack, Finder, PDFs.
- If a site loads stuff while you scroll and the stitch looks off, bump "wait between scrolls" up a bit in settings.
- Any key, click or scroll stops a long shot early and keeps what he has so far.
- **Combining into one PDF:** *flowing* stacks shots down the page like a document. *one per page* gives every shot its own page.
- Drop your own pictures into `~/Pictures/Gobble` and they show up in the sketchbook too.

## Found a bug?

[Open an issue](https://github.com/How2Invade/gobble/issues/new/choose). Say your macOS version and what you were capturing, and a screen recording helps a lot.

## Making a release

```sh
./scripts/release.sh 1.1
```

Builds a signed `Gobble.dmg`, updates `appcast.xml` (for updates) and `Casks/gobble.rb` (for Homebrew). Then commit those two and upload the dmg to a GitHub release named `v1.1`.

## Credits

Fonts: [Gloria Hallelujah](https://fonts.google.com/specimen/Gloria+Hallelujah) (OFL) and [Homemade Apple](https://fonts.google.com/specimen/Homemade+Apple) (Apache 2.0). Updates by [Sparkle](https://sparkle-project.org).

Made by [Meet Mangaonkar](https://meetmangaonkar.me). MIT license.
