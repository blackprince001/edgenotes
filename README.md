# EdgeNotes

Sticky notes that sit on the edge of your Mac screen. The notes stand in a deck of coloured cards. Click a card and the note slides out. Click anywhere else and it slides back.

Inspired by [Hold My Notes](https://holdmynotes.app/).

## Build

You need macOS 14 or later and the Xcode command line tools.

```sh
./build.sh
open EdgeNotes.app
```

`build.sh` compiles a release build and wraps it in `EdgeNotes.app` with an ad-hoc signature. Copy the app to `/Applications` if you want it in Spotlight.

## Releases

Push a tag like `v1.0.0` and GitHub Actions builds the app for Apple silicon and Intel, packs it into `EdgeNotes-1.0.0.dmg`, and attaches it to a GitHub release. To make the DMG yourself, run `VERSION=1.0.0 ./build.sh && VERSION=1.0.0 ./make-dmg.sh`.

The app is not signed with an Apple Developer ID, so the first time you open a downloaded copy macOS will refuse. Right-click the app and choose **Open**, or run `xattr -dr com.apple.quarantine /Applications/EdgeNotes.app`.

## Use

- Click a card to open its note. Press ⌘↩ or Esc, click ✓, click the card again, or click outside the note to put it back.
- Click `+` under the deck, or press ⌥⌘N anywhere, for a new note.
- Drag `+` to move the deck. Drop it on the left or right half of the screen and it snaps to that edge, at the height you let go. The menu bar icon can also switch sides.
- ⌥⌘O reopens the last note.
- The swatch at the bottom of a note opens a palette of 12 colours.
- The size button at the bottom of a note makes its text bigger or smaller. Your last choice becomes the default for new notes.
- The archive button takes a note off the deck. Archived notes are under **Archived** in the menu bar icon, and opening one puts it back.
- **Keep Deck Open** in the menu bar icon switches between the full deck and a small pill that fans out on hover.

The buttons at the bottom of a note hide after two seconds so the writing can use the space. Rest the pointer along the bottom edge to bring them back.

Notes save as you type. Empty notes are dropped when you close them.

## Where notes live

Each note is its own Markdown file in a folder. By default that folder is `EdgeNotes` in iCloud Drive:

```
~/Library/Mobile Documents/com~apple~CloudDocs/EdgeNotes/
```

That gives you sync for free. Every Mac signed in to the same Apple ID runs EdgeNotes against the same notes, and on an iPhone or iPad you can read and edit them in the Files app. When a file changes on another device, the deck updates as soon as iCloud brings the change down. If the same note is edited in two places at once, the newer save wins.

A file looks like this:

```
---
id: F7D3926E-025A-40EE-B14F-685DFFA4B661
title: Groceries
color: 1
archived: false
updated: 2026-11-15T13:56:39.000Z
---
apples
4x banana
```

**Notes Folder** in the menu bar icon shows the folder in Finder or switches to another one (Dropbox, a Syncthing folder, an Obsidian vault). Your current notes are copied into the new folder. If iCloud Drive is off, notes stay on this Mac in `~/Library/Application Support/EdgeNotes/Notes/`.

Only one copy of EdgeNotes runs at a time, so two copies can't overwrite each other's notes. Files are plain text and not encrypted.

## Code

| File | What's in it |
|---|---|
| `Sources/Model.swift` | The note model, colours and font |
| `Sources/NoteFile.swift` | Reading and writing one note as Markdown |
| `Sources/Store.swift` | The notes in memory, kept in step with the notes folder |
| `Sources/Views.swift` | The deck, the cards and the note, in SwiftUI |
| `Sources/Windows.swift` | The deck's hover tracking and the spring that moves the note window |
| `Sources/AppDelegate.swift` | Windows, opening and closing notes, menus |
| `Sources/HotKeys.swift` | The global shortcuts |
| `scripts/make-icon.swift` | Draws the app icon. Rebuild `Resources/AppIcon.icns` with the steps at the top of the file |

There are no dependencies.

Notes are written in [Excalifont](https://plus.excalidraw.com/excalifont) by Excalidraw, bundled in `Resources/` under the SIL Open Font License 1.1. The license text is in `Resources/Excalifont-OFL.txt`.
