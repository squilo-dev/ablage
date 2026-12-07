# Ablage

A clipboard history for macOS 26 and later. Ablage keeps everything you copy and shows it in a bar at the bottom
of the screen. It works much like Paste, and it can import your history and pinboards from Paste.

![History in the panel](docs/panel.png)

[Deutsch](README.de.md) · *Ablage* is German for a tray or shelf where you put things down.

## Features

- **History** of text, rich text, links, images, files and colours, newest first. Copying something again moves it
  to the front instead of adding a duplicate.
- **Pinboards** for items you want to keep: name, colour, order by dragging.
- **Search** across titles, text, links, file names, app names and text recognised in images, with filters for
  type, app, pinboard and date. Filter words turn into filters as you type a space: `mail link meeting` finds links
  from Mail that contain “meeting”. ⌫ right after turns the word back into text.
- **Preview** (Space), **edit** (⌘E: rich text, links, colours, rotate images, remove an image background,
  extract text), **rename** (⌘R), new text item (⌘N).
- **Paste** straight into the active app or only to the clipboard, optionally always as plain text.
- **Import from Paste**: history, pinboards, titles, apps and dates.
- Lives in the menu bar, no Dock icon. Everything stays on your Mac: no sync, no analytics.

![Search with a filter](docs/search.png)

The interface is in German.

## Requirements

- macOS 26 or later on a Mac with Apple silicon. Tested on macOS 27.2.

## Install

### Download

1. Download `Ablage-x.y.z.zip` from [Releases](https://github.com/squilo-dev/ablage/releases/latest) and unzip it.
2. Move `Ablage.app` to your Applications folder.
3. Open it. The first time, macOS blocks it, because Ablage is not notarized (that needs a paid Apple developer
   account). Open System Settings → Privacy & Security, scroll down to the message about Ablage and click
   **Open Anyway**.
   If macOS says the app is damaged, run `xattr -dr com.apple.quarantine /Applications/Ablage.app` in Terminal
   and open it again.
4. Allow clipboard access when macOS asks (see [Permissions](#permissions)).

### Build from source

```sh
xcode-select --install        # once, if the Command Line Tools are missing (Swift 6.2, no Xcode needed)
git clone https://github.com/squilo-dev/ablage.git
cd ablage
./build.sh install            # builds and copies to ~/Applications/Ablage.app
open ~/Applications/Ablage.app
./build.sh test               # optional: runs all tests
```

`./build.sh` only builds `build/Ablage.app`, `./build.sh icon` redraws the icon, `./build.sh zip` packs a release
ZIP. There are no external packages.

## Opening Ablage

- ⇧⌘V (change it under Einstellungen > Tastenkürzel). ⇧⌘V or Esc closes the panel again.
- Click the menu bar icon; right-click for the menu (pause, settings, quit).
- Opening Ablage.app again shows the settings, the way back if both the icon and the shortcut are turned off.
- URL scheme: `ablage://show`, `ablage://show?list=<history|pinboard name>`, `ablage://search?q=<text>`,
  `ablage://hide`, `ablage://settings?tab=<allgemein|tastenkürzel|datenschutz|daten>`.
  `q` counts as pasted text, so filter words in it don't become filters.

## Keys in the panel

| Key | Action |
|---|---|
| ← / → | previous / next item |
| ↩ or double-click | paste |
| ⇧↩ | paste as plain text |
| ⌘C | copy to the clipboard only |
| Space | preview |
| ⌘O | open (link in the browser, file in its app) |
| ⌘E / ⌘R / ⌘N | edit / rename / new text item |
| ⌫ / ⌘Z | delete / undo delete |
| typing or ⌘F | search; ⌘F again opens the filters |
| ⌘← / ⌘→ | previous / next list (history, pinboards) |
| ⇧⌘N | new pinboard |
| ⌘T | pause / resume capturing |
| ⌘, | settings |

All keys are in [`docs/SPEC.md`](docs/SPEC.md) §5, the settings in §8.

## Permissions

- **Clipboard access:** macOS 26 asks whether Ablage may read what other apps copy. Without “Allow”, Ablage
  saves nothing. You can change it under System Settings → Privacy & Security. The panel and the privacy settings
  tell you when access is missing.
- **Accessibility:** only needed to paste into the active app, because Ablage presses ⌘V there for you. Without
  it, the panel asks on the first paste (allow Accessibility, or copy to the clipboard for now). Ablage is signed
  with the hardened runtime, so other programs can't load code into it to borrow the permission.

The release and self-built apps are signed ad hoc. macOS ties the Accessibility permission to the signature, so
after an update or rebuild you have to grant it again (remove the entry and add Ablage again). If you rebuild a
lot, create a code signing certificate named “Ablage Lokal Signatur” in your keychain; `build.sh` then signs with
it and the permissions stay.

## Data and privacy

- Data lives in `~/Library/Application Support/Ablage/` (an SQLite database plus files for images and content),
  settings in the domain `local.ablage`. None of it leaves your Mac.
- **Ablage saves everything you copy**, including passwords and other content that password managers mark as
  concealed or transient. There are no exclusion rules. Pause capturing (⌘T in the panel, or the menu bar menu)
  when you don't want something saved.
- The only network access is for links: for a copied link Ablage loads the page once (title, image), and the
  preview (Space) of a link shows the page itself. One-time links such as sign-in links can get used up that way.
  Turn off „Linkvorschauen laden“ under Einstellungen > Datenschutz to stop it.
- Text recognition in images runs on your Mac (Vision).

## Import from Paste

Use Einstellungen > Daten > „Aus Paste importieren …“, or the command line:

```sh
Ablage --import-paste <folder>/db.sqlite --dry-run   # dry run, saves nothing
Ablage --import-paste <folder>/db.sqlite             # import
```

Import a copy of Paste's database, not the live one. The import only reads the file. It keeps dates, titles, apps
(with icon and header colour) and pinboards, and you can run it again: a second run imports nothing twice. The
output shows counts only, no content. On the command line, quit Ablage first: while Ablage uses the same data
folder, the import stops (a dry run still works). Exit codes: 0 done, 1 file missing, 2 import failed, 3 done
with errors for single items, 4 Ablage is running.

Imported items keep their date from Paste, and „Verlauf behalten“ applies to them: anything in the history older
than the set period (default one month) is deleted at the next clean-up (at launch, then hourly) without asking.
Pinned items stay. To keep the whole history, set „Verlauf behalten“ to „Unbegrenzt“ before importing. How Paste
stores its data is described in [`docs/IMPORT.md`](docs/IMPORT.md).

## Development

```sh
swift build
ABLAGE_TEST_TMPDIR=/path/to/scratch swift test
.build/debug/Ablage --snapshot /path/to/scratch [--scene <name>] [--appearance light|dark|both]
.build/debug/Ablage --list-scenes
```

Snapshots render every view with sample data to PNG files without showing a window. The images above come from
there.

Environment variables for tests and trial runs, so nothing touches real data or the real clipboard:

| Variable | Effect |
|---|---|
| `ABLAGE_DATA_DIR=<folder>` | data and settings (`<folder>/preferences.plist`) in this folder instead of the default |
| `ABLAGE_PASTEBOARD=<name>` | watches and writes a named pasteboard instead of the general one |
| `ABLAGE_DISABLE_HOTKEY=1` | registers no global shortcuts |
| `ABLAGE_DOCK_ICON=1` | runs with a Dock icon, for tools that only drive apps in the Dock |
| `ABLAGE_TEST_TMPDIR=<folder>` | tests only: where temporary test data goes |
| `ABLAGE_PASTE_STORE_COPY=<copy>/db.sqlite` | tests only: import test against a copy of a real Paste database |
| `ABLAGE_LIVE_WINDOW_TESTS=1` | tests only: window tests with real windows (editor, search field) |

A trial instance starts like this (the variables only apply at launch, not to an instance that is already
running):

```sh
open -a build/Ablage.app --env ABLAGE_DATA_DIR=/path/to/scratch --env ABLAGE_PASTEBOARD=ablage.trial \
  --env ABLAGE_DISABLE_HOTKEY=1 "ablage://show"
```

| Path | Contents |
|---|---|
| `Sources/AblageCore` | data model, SQLite store, capture, search, import, settings |
| `Sources/AblageUI` | panel, cards, search, pinboards, preview, editing, settings, snapshots |
| `Sources/Ablage` | app entry point and command line |
| `Tests/` | tests for both modules (swift-testing) |
| `docs/SPEC.md` | behaviour, keys, settings |
| `docs/ARCHITECTURE.md` | how the code is built |
| `docs/IMPORT.md` | Paste's data format and the import |
| `icon/make_icon.swift` | draws the app icon |

## Uninstall

1. Turn off „Beim Anmelden öffnen“ under Einstellungen > Allgemein, then quit Ablage.
2. Delete `Ablage.app`.
3. Delete data and settings: `rm -rf ~/Library/Application\ Support/Ablage` and `defaults delete local.ablage`.
4. Remove the permissions: `tccutil reset All local.ablage`.

## Limitations

- No Quick Paste (⌘1–9), no Paste Stack, no exclusion rules, no sync between devices, no iPhone or iPad app.
- The clipboard is checked every 0.25 s. If you copy twice within that time, the first copy is missing from the
  history. If an app is slow to deliver its content, Ablage waits up to 60 s as long as nothing new is copied.
  Extra formats from a slow app (such as file icons) get 1 s each and 3 s in total; whatever is still missing is
  not saved.
- Content copied again moves to the front and takes the formatting and app of the new copy. Pinned items keep
  their content.
- Content from an iPhone or iPad (Universal Clipboard) shows up without an app. When it expires, macOS puts the
  previous copy back; that doesn't count as a new copy.
- Ablage can't tell whether another app uses the same global shortcut. If Paste is still running, Einstellungen >
  Tastenkürzel warns you, because Paste also opens with ⇧⌘V.
- Content of unknown types is saved and can be pasted, but has no preview.
- ⌘Z restores deleted items for up to an hour (the last 20 deletions, only while Ablage is running). „Verlauf
  löschen …“ can't be undone.
- Not specifically tested: launch at login after a restart, the embedded web page in the link preview, dragging
  cards into other apps, external displays.
- Not notarized (see [Install](#install)).

## License

[MIT](LICENSE). Ablage is not affiliated with Paste or its makers, nor with Apple.
