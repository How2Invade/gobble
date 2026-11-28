<p align="center">
  <img src="Resources/icon.png" width="160" alt="Gobble">
</p>

<h1 align="center">Gobble</h1>

<p align="center">a little guy who lives on your Mac and eats screenshots.</p>

---

Double tap <kbd>⌥ option</kbd> anywhere and he pops up. Tap him and you get a dial:

- **snap**: drag over anything, or just click a window. Space grabs the whole screen.
- **long shot**: pick the part that scrolls. He scrolls it for you and stitches everything into one tall picture. Sticky headers and footers don't get repeated.
- **page shot**: same thing, but you get a proper PDF with page 1, page 2, page 3. Pages get cut in the gaps between lines, so text doesn't get sliced in half.
- **my belly**: drag pictures or PDFs onto his face and he eats them. Or select files in Finder and call him. He'll ask if he can eat them. Reorder, then spit it all out as one PDF, PNG or Word doc.
- **mark it up**: arrows, boxes and highlighter, all in the same doodle style. Saves a marked copy, your original stays as is.
- **pin it**: stick any shot on top of everything while you work. Drag it around, pinch to resize, double click to close.
- **copy text**: grab the words out of any shot, straight to your clipboard.
- **sketchbook**: everything you've taken, in a clean grid or list, grouped by day. Search finds words *inside* your screenshots. Filter, star, rename, combine, export.

Or skip him: <kbd>⌥⇧1</kbd> snap, <kbd>⌥⇧2</kbd> long shot, <kbd>⌥⇧3</kbd> page shot. Change them or turn them off in settings.

Click his face for the dial (or press 1 to 6), double click it to jump to the sketchbook, right click for a menu. Poke him a few times and see what happens.

The first time you open him, a quick tour sets up the permissions and shows you around. You can replay it from settings.

He's not in your dock. He shows up there only while the sketchbook is open, and tucks himself away when you're done.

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

## Combining into one PDF

**flowing** (default) stacks your shots down the page like a document and only starts a new page when it's full. Tall shots carry on to the next page, cut between lines. **one per page** gives every shot its own centered page.

## Install

You need macOS 14 or newer and Xcode (or the command line tools).

```
git clone https://github.com/How2Invade/gobble.git
cd gobble
./build.sh install
```

That builds `Gobble.app`, puts it in `~/Applications` and opens it. First launch asks for two permissions:

- **Screen Recording**: so he can see what to capture
- **Accessibility**: so he can scroll pages for you and hear the double tap

## Settings

Pick the key you double tap (option, control, command or shift), A4, Letter or screen-sized pages, margins, the ⌥⇧ shortcuts, where shots get saved (`~/Pictures/Gobble` by default), how long to wait between scrolls for slow sites, sounds, menu bar icon and open at login.

## Tips

- Long shot and page shot work in pretty much anything that scrolls: Safari, Chrome, Notes, Slack, Finder, PDFs.
- If a site loads stuff while you scroll and the stitch looks off, bump "wait between scrolls" up a bit.
- Press <kbd>esc</kbd> during a scroll to stop early and keep what he has so far.
- Shots are plain files in a normal folder. Drop your own pictures in there and they show up in the sketchbook too.

## Credits

Fonts: [Gloria Hallelujah](https://fonts.google.com/specimen/Gloria+Hallelujah) (OFL) and [Homemade Apple](https://fonts.google.com/specimen/Homemade+Apple) (Apache 2.0).

Made by Meet Mangaonkar.
