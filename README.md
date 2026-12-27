# EdgeNotes

Sticky notes that sit on the edge of your Mac screen. The notes stand in a deck of coloured cards. Click a card and the note slides out. Click anywhere else and it slides back.

See it working at [blackprince001.github.io/edgenotes](https://blackprince001.github.io/edgenotes/).

Inspired by [Hold My Notes](https://holdmynotes.app/).

## Install

You need macOS 14 or later, on Apple silicon or Intel.

1. Download the DMG from the [latest release](https://github.com/blackprince001/edgenotes/releases/latest).
2. Open it and drag EdgeNotes to Applications.
3. Open EdgeNotes. macOS asks once whether to open an app from the internet; click **Open**. The deck appears at the edge of the screen, and there's an icon in the menu bar but none in the Dock.

## Build

You need macOS 14 or later and the Xcode command line tools.

```sh
./build.sh
open EdgeNotes.app
```

`build.sh` compiles a release build and wraps it in `EdgeNotes.app` with an ad-hoc signature. Copy the app to `/Applications` if you want it in Spotlight.

## Releases

Xcode Cloud builds signed releases. After its Developer ID archive, `ci_scripts/ci_post_xcodebuild.sh` packs the app into `EdgeNotes-<version>.dmg` and attaches it to the GitHub release for that version, creating the release if needed. The workflow needs a `GITHUB_TOKEN` secret: a fine-grained GitHub token with **Contents: read and write** on this repo.

An unsigned DMG can still be built by hand from the Actions tab (the Release workflow), or locally with `VERSION=1.0.0 ./build.sh && VERSION=1.0.0 ./make-dmg.sh`.

### Signed builds from Xcode

`EdgeNotes.xcodeproj` is generated from `project.yml` (run `xcodegen` after editing it) and uses the same `Sources/` and `Resources/`. To make a build that opens on any Mac with no warning:

1. Open `EdgeNotes.xcodeproj`, select the EdgeNotes target, and check your team under **Signing & Capabilities**.
2. Set the scheme's destination to **Any Mac** so the build covers Apple silicon and Intel.
3. **Product → Archive**, then in the Organizer: **Distribute App → Direct Distribution**.
4. When Apple has notarised it, export the app and run `./make-dmg.sh` on it, or attach the app to the release.

This needs a paid Apple Developer Program membership.

### Signed builds from the terminal

```sh
VERSION=0.2.1 scripts/release-signed.sh
```

This builds, signs and notarises the app and its DMG. If the GitHub release for that version exists, it uploads the DMG there. The one-time setup is at the top of the script.

### Unsigned builds

A DMG from the Release workflow or a plain `./build.sh` has no Developer ID signature, so on another Mac macOS says it "could not verify" EdgeNotes and offers to move it to the Bin. Choose **Done**, not **Move to Bin**. Then either:

- open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to the EdgeNotes message, or
- run this once in Terminal after copying the app to Applications:

  ```sh
  xattr -dr com.apple.quarantine /Applications/EdgeNotes.app
  ```

## Use

- Click a card to open its note. Press ⌘↩ or Esc, click ✓, click the card again, or click outside the note to put it back.
- Click `+` under the deck, or press ⌥⌘N anywhere, for a new note.
- Drag `+` to move the deck. Drop it on the left or right half of the screen and it snaps to that edge, at the height you let go. **Deck** in the menu bar icon can also switch sides.
- Notes can sit on both edges. Drag a card to the other half of the screen, right-click it and choose **Move to Left Side** or **Move to Right Side**, or use the arrow button at the bottom of an open note. Each side holds up to eight cards. The `+` stays with the main deck, and when that moves across, the other cards swap over.
- ⌥⌘O reopens the last note.
- For a checklist, right-click `+` and choose **New Checklist**, or use **New Checklist** in the menu bar icon. Click a box to tick an item. Return adds the next item, Delete on an empty item removes it, and ↑/↓ move between items.
- The checklist button at the bottom of a note turns a note into a checklist (one item per line) and back. On a checklist it can also uncheck everything or remove the ticked items.
- The swatch at the bottom of a note opens a palette of 12 colours.
- The size button at the bottom of a note makes its text bigger or smaller. Your last choice becomes the default for new notes.
- The archive button takes a note off the deck. Archived notes are under **Archived** in the menu bar icon, and opening one puts it back.
- **Deck → Keep Open** in the menu bar icon switches between the full deck and a small pill that fans out on hover.

The buttons at the bottom of a note hide after two seconds so the writing can use the space. Rest the pointer along the bottom edge to bring them back.

Notes save as you type. Empty notes are dropped when you close them.

### Quick capture

Press ⇧⌥Space in any app, or choose **Quick Capture** in the menu bar icon. A small box opens on the screen with the pointer. Type and press Return, and it's a note on the deck. Shift+Return adds a line. Esc, clicking away or the shortcut again closes the box, and what you typed is still there next time.

You can also paste into the box, or drop things on the box or the deck:

- A link becomes a note with the link, titled from the page a few seconds later if **Look up links** is on.
- A picture or screenshot is saved in the notes folder under `attachments/` and linked from the note. It syncs with the note, and the note shows a small preview you can click.
- Code goes in a code block.
- A PDF or any other file is linked where it is, not copied. That link only works on a Mac that has the file at the same place.

### Tidying

A few seconds after you put a note down, EdgeNotes tidies it:

- An untitled note gets a short title, and a note without tags gets up to four. On macOS 26 with Apple Intelligence they come from Apple's on-device model. Elsewhere the suggestions are basic, English only, and often there are none.
- A link gets details added under it: title, authors, abstract and BibTeX for arXiv, description and stars for GitHub, and the page title for anything else. This contacts the linked site. Checklists are skipped.
- A note with something left to do gets a small dot on its card: an unticked box, or a line starting with words like "TODO", "need to" or "remember to" (English only).

Titles, tags and to-dos are worked out on your Mac. Your own words are never changed. An open note says what was added, with one-click undo, and an undone suggestion doesn't come back. Add or remove tags under the title. Notes written before you first ran this version are left alone until you edit them.

**Settings…** in the menu bar icon switches each part off.

### Voice notes

Hold ⌃⌥⌘V and talk, then let go. The recording becomes a note with the audio attached, and the words are written out on your Mac. Audio is never sent anywhere to be transcribed. On macOS 26 and later the Mac may first download Apple's speech model for your language.

A small bar at the bottom of the screen shows the time while you record. Taps under half a second are ignored, and a recording stops and saves itself at 10 minutes. The first press asks for the microphone and speech recognition; press again once you've answered. If the words can't be written out, you still get the recording.

### Share to EdgeNotes

Choose **Share → EdgeNotes** in Safari, Preview, Finder and other apps to make a note from a link, some text, pictures or files up to 50 MB. If you don't see it, turn it on in **System Settings → General → Login Items & Extensions → Sharing**.

Other apps and scripts can add a note with `edgenotes://add?title=…&text=…&url=…`. The link can only add.

### From your iPhone

Save a text file, photo or recording into `Inbox` inside the notes folder and it becomes a note. [Make the iPhone Shortcut](docs/iphone-shortcut.md).

### All Notes and search

Press ⌥⌘L, or choose **All Notes** in the menu bar icon, to see every note: on the deck or archived. Type to search. ↑ and ↓ move through the results, Return or a double-click opens the note from the deck, and Esc clears the search. Opening an archived note puts it back on the deck. You can also edit, archive and delete notes here, and click a tag to see only the notes that have it.

Search finds notes with the words you typed first, then notes that mean something similar, so "tooth appointment" finds "call the dentist". It runs on your Mac with the word and sentence models that come with macOS. The meaning part is rough: it works best with a few concrete words, it sometimes misses or offers something odd, and it only understands English. Other languages are searched by their words.

An open note shows up to three related notes along its bottom edge. Click one to open it. Close the strip with its ✕, and turn it back on in All Notes. On a short note, this strip, the pictures and the tags are hidden to leave room to write.

To search quickly, EdgeNotes keeps an index in `~/Library/Caches/work.pkab.edgenotes`. It's never synced, and it rebuilds itself if you delete it.

## The `note` command

The app is also a command. Link it once:

```sh
sudo ln -s /Applications/EdgeNotes.app/Contents/MacOS/EdgeNotes /usr/local/bin/note
```

`/usr/local/bin` is already on your `PATH`, and `sudo` is needed because the folder belongs to the system. If it says `No such file or directory`, run `sudo mkdir -p /usr/local/bin` first.

```sh
note "try lr warmup on the ablation"
git log --oneline -5 | note --title "Shipped today"
```

Each call writes one new note. The app doesn't need to be running. `note --help` lists the rest.

## AI tools

EdgeNotes includes an [MCP](https://modelcontextprotocol.io) server, so any AI tool that speaks MCP can save notes and answer questions about them. Give the tool this command to run:

```
/Applications/EdgeNotes.app/Contents/MacOS/EdgeNotes mcp
```

In Claude Code, for example:

```sh
claude mcp add --scope user edgenotes -- /Applications/EdgeNotes.app/Contents/MacOS/EdgeNotes mcp
```

It can add, search, read, update, archive and list notes. It can't delete them, and it only touches note files in your notes folder. An AI tool connected this way can read all your notes, archived ones included.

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

A checklist adds `type: checklist` to the header and keeps its items as Markdown task lines, so they show as tick boxes in most Markdown apps:

```
---
id: 0B1A6C2E-3D4F-4A5B-9C8D-7E6F5A4B3C2D
title: Packing
color: 2
archived: false
updated: 2026-11-28T10:12:00.000Z
type: checklist
---
- [x] passport
- [ ] charger
```

**Notes Folder** in the menu bar icon shows the folder in Finder or switches to another one (Dropbox, a Syncthing folder, an Obsidian vault). Your current notes are copied into the new folder. If iCloud Drive is off, notes stay on this Mac in `~/Library/Application Support/EdgeNotes/Notes/`.

Only one copy of EdgeNotes runs at a time, so two copies can't overwrite each other's notes. Files are plain text and not encrypted.

## Code

| File | What's in it |
|---|---|
| `site/` | The website. Plain files; preview with `python3 -m http.server -d site` |
| `Sources/Model.swift` | The note model, colours and font |
| `Sources/NoteFile.swift` | Reading and writing one note as Markdown |
| `Sources/Store.swift` | The notes in memory, kept in step with the notes folder |
| `Sources/AllNotes.swift` | The All Notes window |
| `Sources/Search.swift`, `SearchEngine.swift` | Ranking by words and meaning, and related notes |
| `Sources/VectorIndex.swift`, `Embedder.swift` | The search index and Apple's embeddings |
| `Sources/Related.swift` | Indexing in the background and the related strip |
| `Sources/Views.swift` | The deck, the cards and the note, in SwiftUI |
| `Sources/Tidy.swift`, `Sources/TidyRules.swift` | Tidying quiet notes: marks, undo, to-dos and cleaning model output |
| `Sources/Suggester.swift` | The on-device model and its fallback |
| `Sources/LinkLookup.swift` | Fetching link details safely |
| `Sources/TidyViews.swift`, `Sources/Settings.swift` | Tags, undo and the to-do dot; the settings window |
| `Sources/Windows.swift` | The deck's hover tracking and the spring that moves the note window |
| `Sources/CLI.swift`, `Sources/MCP.swift` | The `note` command and the MCP server |
| `Sources/NoteFolder.swift` | Reading and writing note files without the app |
| `Sources/AppDelegate.swift` | Windows, opening and closing notes, menus |
| `Sources/HotKeys.swift` | The global shortcuts |
| `Sources/Voice.swift` | Voice notes: recording and transcription |
| `Sources/Inbox.swift` | Files dropped in `Inbox` become notes |
| `ShareExtension/`, `Sources/Handoff.swift`, `Sources/ShareURL.swift` | Share → EdgeNotes and `edgenotes://` links |
| `project.yml`, `Config/Info.plist` | The Xcode project definition, for signed releases |
| `scripts/release-signed.sh` | Signed, notarised DMG from the terminal |
| `scripts/make-icon.swift` | Draws the app icon. Rebuild `Resources/AppIcon.icns` with the steps at the top of the file |

There are no dependencies.

Notes are written in [Excalifont](https://plus.excalidraw.com/excalifont) by Excalidraw, bundled in `Resources/` under the SIL Open Font License 1.1. The license text is in `Resources/Excalifont-OFL.txt`.

## Licence

You may use and change this, at work too. You may not offer other people a product that competes with it, even a free one. [LICENSE](LICENSE) has the full terms (PolyForm Perimeter 1.0.1).

If you pass on a copy, changed or not, keep the licence and its Required Notice line. If you're using it, or want to do something the licence doesn't allow, [open an issue](https://github.com/blackprince001/edgenotes/issues). I'd like to know.

Excalifont is Excalidraw's and keeps its own licence, as above.
