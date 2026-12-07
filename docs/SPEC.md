# Ablage – Spezifikation

Ablage is a macOS clipboard manager. Its behaviour and layout are close to Paste 7 (pasteapp.io), from which it can import; the look is native macOS 26+ (Liquid Glass) with its own icon. It must not use Paste's name, logo, icon, sounds or other assets. Ablage is not affiliated with Paste or its makers.

## 1. Scope

In scope:
1. **Verlauf** – capture everything copied (text incl. rich text, links, images, files, colours), keep a history, de-duplicate, retention.
2. **Suche** – full-text search across history and all pinboards, including text in images (OCR).
3. **Filter** – Typ, App, Pinboard, Datum; inline filter suggestions/tokens while typing.
4. **Pinboards** – named, coloured lists; pin/unpin; switch with ⌘←/⌘→.
5. **Plain Text** – paste as plain text (⇧↩), setting "Immer als reinen Text einfügen".
6. **Bearbeiten** – edit text (rich: bold/italic/underline/strikethrough), links, colours, images (rotate, remove background, extract text), rename (title), new text item.
7. **Vorschau** – Space opens a large Quick-Look-style preview.
8. **Einstellungen** – see §8.
9. **Import aus Paste** – one-time import of an existing Paste history and its pinboards.

Explicitly OUT of scope: Paste Stack, Quick Paste (⌘1–9), ignore rules (app exclusion list, transient/confidential filters), Intelligent Clipboard, MCP server, Shortcuts actions, sync of any kind, iOS, shared pinboards, licensing/paywall/onboarding marketing.
Consequence of declining ignore rules: Ablage stores everything that is copied, including content marked concealed/transient. Do not add filtering for it.

## 2. Technical constraints

- macOS 26+ only (developed on macOS 27.2, Apple silicon). Swift tools 6.2, Swift 6 language mode, `platforms: [.macOS(.v26)]`.
- **Only Command Line Tools are installed, no Xcode.** No `xcodebuild`, no `.xcodeproj`, no `actool`, no `.xcstrings` compilation, no Interface Builder. Build with SwiftPM (`swift build`, `swift test`, swift-testing `import Testing`).
- **No external package dependencies** (the build stays self-contained). Use system frameworks only: AppKit, SwiftUI, Observation, SQLite3 (`import SQLite3`, link `sqlite3`; FTS5 is available), Carbon (global hot keys), Vision (OCR, background removal), QuickLookUI/Quartz, LinkPresentation, ServiceManagement (login item), CoreImage, UniformTypeIdentifiers, ApplicationServices (AX, CGEvent).
- Bundle id `local.ablage`, app name **Ablage**, `LSUIElement = YES` (menu bar app, no Dock icon), URL scheme `ablage://`.
- Signing: with a self-signed certificate „Ablage Lokal Signatur“ from the keychain if present (permissions survive rebuilds), otherwise ad-hoc (`codesign --force --sign -`); release ZIPs are always ad-hoc. Consequence of ad-hoc: Accessibility permission must be re-granted after each rebuild of the installed app, so direct paste is covered by unit tests and a clear permission UI.
- Data directory: `~/Library/Application Support/Ablage/` (SQLite DB + blob files). Overridable with env `ABLAGE_DATA_DIR` (tests, e2e, snapshots must use this, never the real dir).
- Debug/test env switches (implement in foundation, keep working):
  - `ABLAGE_DATA_DIR=<dir>` – data location.
  - `ABLAGE_PASTEBOARD=<name>` – monitor/write a named `NSPasteboard(name:)` instead of `.general`.
  - `ABLAGE_DISABLE_HOTKEY=1` – don't register global hot keys.
  - CLI: `Ablage --snapshot <outdir> [--scene <name>] [--appearance light|dark|both]` renders registered UI scenes with fixture data to PNG and exits (no window server interaction beyond offscreen rendering, no status item).
  - CLI: `Ablage --import-paste <path-to-paste-db.sqlite> [--dry-run]` imports and exits (prints a summary).
  - URL scheme: `ablage://show`, `ablage://show?list=<history|pinboard-name>`, `ablage://search?q=<text>`, `ablage://settings`, `ablage://hide`.
- Do not set `NSPasteboard.ContentsOptions.currentHostOnly` when writing. Universal Clipboard (Handoff to iPhone) must keep working for everything Ablage writes.
- Pasteboard privacy (macOS 15.4+): see `NSPasteboard.accessBehavior` and the detection APIs in the SDK header `AppKit.framework/Headers/NSPasteboard.h`. Ablage must detect when it is not allowed to read the general pasteboard and show a clear German hint how to allow it (Systemeinstellungen path). Paste's equivalent: "Allow Pasteboard Access … saves nothing until it is granted".

## 3. Data model and semantics

Store in SQLite (own thin wrapper over the SQLite3 C API, WAL mode, migrations table). Large binary payloads go to content-addressed blob files (sha256) in the data dir; small ones may be inline.

- **Item**: id (UUID), kind (`text`, `link`, `image`, `file`, `color`), optional user title, plain text (for preview/search: text content, URL, hex, file names), rich-text flag, link URL + fetched link title/icon, colour value, file URLs, image size + thumbnail, character count, checksum (of the normalized content, used for de-duplication), source app (bundle id + name), createdAt, lastCopiedAt, updatedAt, OCR text, `inHistory` flag, optional `pinboardId` + order within pinboard, optional `importSourceId` (for idempotent Paste import).
- **Representations**: every pasteboard type of every pasteboard item that was captured (UTI + data/blob ref), so re-pasting reproduces the original faithfully (rich text, HTML, file URLs, images, app-specific types).
- **Pinboard**: id, name, colour (preset palette of 9 colours: system colours, pink as an own rose because `systemPink` looks almost like red; every pair must stay clearly apart in light and dark mode), sort order.
- **App**: bundle id, display name, icon PNG, header colour (dominant colour of the icon, computed once).
- Membership (Paste semantics): an item is in the history (`inHistory`) and/or in **at most one** pinboard. Pinning keeps it in history; pinning into another pinboard moves it. Removing from history deletes the row unless it is pinned (then only `inHistory = false`). ⌫ acts on the list in view: in a pinboard it removes the item from that pinboard (deleted unless it is in history); on search results it deletes the item from every list. "Vom Pinboard lösen" keeps an item that is in history at its place; a pinned-only item returns to the front of the history. Deleting a pinboard deletes its items that are not in history. Retention and "Verlauf löschen" never touch pinned items (they only clear `inHistory` or delete unpinned rows). Imported items keep their dates, retention applies to them too.
- **De-duplication**: when copied content has the same checksum as an existing history item, do not create a new item; bump `lastCopiedAt`, set `inHistory = true`, move it to the front. A re-copy behaves like new content (Paste 6.6.7/7.1): the item takes the representations, rich-text flag and source app of the newest copy. Pinned items keep their content and app; imports never replace newer content.
- **Own writes**: when Ablage writes an item to the pasteboard it adds a private marker type (`local.ablage.item-id`) containing the item id. When the monitor sees that marker it only bumps that item to the front (no new item). Plain-text pastes of an item also count as that item.
- **Retention** ("Verlauf behalten"): 1 Tag / 1 Woche / 1 Monat (default) / 1 Jahr / Unbegrenzt. Applied on launch and periodically. Lowering it asks for confirmation if older items exist.
- **Item kinds / classification** (follow `paste-online-features.md` §8):
  - Colour: a string that is exactly a 6-digit hex, with `#` or containing at least one A–F letter (`#1A2B3C`, `1a2b3c`); `123456` stays text. `#FFF`, `rgb()`, names stay text. Also NSColor pasteboard type → colour.
  - Link: the whole trimmed string is a single http(s)/mailto URL, or a URL pasteboard type without file URL.
  - File: one or several file URLs (an image file copied in Finder is a File, not an Image).
  - Image: image data (PNG/TIFF/JPEG/HEIC/PDF-image) without file URL.
  - Text: everything else (rich text kept).

## 4. Capture

- Poll `changeCount` (~0.25–0.3 s). Read pasteboard contents off the main thread where safe; never block the UI; never freeze when another app is slow to provide data (timeouts / lazy providers).
- Record the frontmost app at copy time as source app. Content from another device (Universal Clipboard) has no source app, and the local copy macOS puts back when that content expires is not a new copy.
- Every copy that is seen keeps its own content and source app, also while an earlier copy is still being read. Copies with several pasteboard items use all items (text, search, checksum, plain-text paste).
- Copies from multi-format apps (Word, browsers) must create exactly one item. A copy must not be lost when the user switches apps right after copying.
- Pause: "Pausieren" for 15 Minuten / 1 Stunde / 8 Stunden / Bis morgen / Bis zur Fortsetzung. While paused nothing is captured; status visible in menu bar menu and panel ("Pausiert bis 14:30").
- Images: generate a thumbnail for cards; OCR (Vision `VNRecognizeTextRequest`, languages de + en, accurate) runs in the background after capture and feeds search.
- Link previews (setting "Linkvorschauen laden", default on): fetch page title + icon/image with LinkPresentation a few seconds after capture, store on the item.

## 5. Panel (main UI)

Bottom bar similar to Paste. Requirements:
- Opens with **⇧⌘V** (configurable; with `ABLAGE_DISABLE_HOTKEY` off) and via menu bar icon click / URL scheme. ⇧⌘V again or Esc hides it.
- `NSPanel` that does **not** activate Ablage (non-activating), so the app the user was working in stays frontmost and receives the paste. It still takes keyboard input (search field, arrows).
- Spans the full width of the screen the user is working on (screen with the mouse pointer / key window), anchored at the bottom with margin, floating above other windows, all Spaces + full-screen apps. Liquid Glass look (`glassEffect` / `NSGlassEffectView`), follows light/dark mode, rounded corners. Hidden from screen sharing unless setting "Bei Bildschirmfreigabe anzeigen" is on (`sharingType`).
- Height adjustable by dragging the top edge; small heights switch to a compact card layout. Height persists.
- Toolbar (top): list tabs – "Verlauf" + pinboards (colour dot + name) + "+" button; search field (typing anywhere starts search); filter button; pause indicator.
- Card strip: horizontal scroll, newest first, square-ish rounded cards. Card anatomy:
  - Header band in the source app's header colour: app icon, title (user title or type name "Text", "Link", "Bild", "Datei", "Farbe"), relative time ("Gerade eben", "vor 5 Min.", "Gestern", date).
  - Body: text preview (rich text rendered, first lines), link (preview image or favicon + page title), image thumbnail, file icon(s)/QuickLook thumbnail, colour swatch filling the body with hex.
  - Footer: "1.234 Zeichen" for text, URL host for links, "1920 × 1080" for images, file name / "3 Dateien" for files.
  - Selected card: accent outline. Pinned items show their pinboard colour as a small dot.
- Selection & keys inside the panel (no Quick Paste, no Paste Stack):

| Key | Action |
|---|---|
| ← / → | previous / next item |
| ⌘↑ / ⌘↓ | first / last item |
| ⇧← / ⇧→, ⌘A | extend selection / select all in current list |
| click / ⌘-click / ⇧-click | select / toggle / range |
| ↩ or double-click | paste selected item(s) |
| ⇧↩ | paste as plain text |
| ⌘C | copy to clipboard only (panel closes) |
| Space | preview |
| ⌘O | open (link in browser, file in default app) |
| ⌘R / click on title | rename |
| ⌘E | edit |
| ⌘N | new text item |
| ⌫ | delete (confirmation when more than one: "3 Einträge löschen?") |
| ⌘Z | undo last delete |
| ⌘F / typing | search; ⌘F again opens filter browser (also when the results have the focus); Tab toggles field ↔ results; ↩ in field moves to results; in the filter browser Tab / ⌥Tab (⇧Tab) move to the next / previous section |
| ⌘G | jump from a search result to the list where it lives |
| ⇧⌘N | new pinboard |
| ⌘← / ⌘→ | previous / next list (configurable) |
| ⌘T | pause / resume |
| ⌘, | settings |
| Esc | close search, otherwise hide panel |

- Pasting: write the item's representations to the pasteboard (plain text: only `public.utf8-plain-text`), hide panel, then — if "Einfügen: In aktive App" and Accessibility is granted — post ⌘V via `CGEvent` to the frontmost app, ignoring modifiers the user is still holding. Without Accessibility: show Paste-like prompt "Direkt in <App> einfügen?" with "Bedienungshilfen erlauben" / "Nicht jetzt, in die Zwischenablage kopieren" (+ "Nicht mehr fragen"). Multiple selected items are joined with newlines in selection/visual order (text-like kinds); images/files: paste as multiple pasteboard items.
- Context menu (right-click on card): Einfügen in <App>, Als reinen Text einfügen, Kopieren, Vorschau, Öffnen / Öffnen mit ▸, Im Finder zeigen (files), Umbenennen, Bearbeiten, Duplizieren, Anheften an ▸ (pinboards + "Neues Pinboard …") / Vom Pinboard lösen, Im Verlauf zeigen / In „<Pinboard>“ zeigen (search results), Teilen ▸ (NSSharingServicePicker), Löschen (last, after a separator). "Vom Pinboard lösen" instead of "Lösen", so it does not read like "Löschen".
- Drag and drop: drag cards out into other apps (all representations; images as file promise/file too); drag cards onto a pinboard tab to pin; reorder items inside a pinboard; reorder pinboard tabs.
- Empty states: "Verlauf ist leer", "Pinboard ist leer", "Nichts gefunden".
- After a new copy, the history list scrolls to and selects the new first item (if panel is open). The panel remembers the last list; it reopens on Verlauf after a new copy.
- Performance: opening the panel < 150 ms with 10 000 items; lazy loading of cards; thumbnails only.

## 6. Search and filters

- Scope: history + all pinboards. Fields: title, text, link title/URL, file names, app name, OCR text. Newest first. Match highlighting in cards (text, link title/URL, recognised text on image cards, file names: in the footer of a single file, as a line below the icons for several files and on compact cards).
- FTS5 with `unicode61 remove_diacritics 2`, prefix matching per token; typo tolerance (e.g. trigram or edit-distance fallback when FTS finds nothing).
- Inline filter suggestions while typing, at word starts: app names ("chr" → Google Chrome), type words in German and English (text/Text, link/Link, bild/image, datei/file, farbe/color), pinboard names, date words (heute, gestern, diese Woche, letzte Woche, diesen Monat, letzten Monat). Accepting a suggestion turns it into a token in the field; tokens are removable. Example: "mail link meeting" → App Mail + Typ Link + Wort "meeting".
- Typed straight through, without accepting suggestions, the example gives the same result: when a typed space finishes a word (or two or three words) that equals a type word, date word, pinboard name or app name exactly and only one filter fits, it becomes a token. Not for pasted text, not when the words could still go on to a longer name ("digital color" of "Digital Color Meter"), not when one word fits two filters ("fotos": Typ Bild and App Fotos), not after Esc closed the suggestions for that word. ⌫ right after turns the token back into the typed words; the same words then stay text.
- Filter browser (button or ⌘F while searching): sections Typ, App, Pinboard (multi-select), Datum.
- ⌘G / context "Im Verlauf zeigen" jumps to the item's list and selects it.

## 7. Pinboards, Preview, Edit

- Pinboards: create (+ / ⇧⌘N, sheet "Neues Pinboard" with name + colour), rename inline/edit sheet ("Pinboard bearbeiten"), delete with confirmation ("„X“ löschen? Das Pinboard und alle Inhalte werden gelöscht. Das kann nicht rückgängig gemacht werden."; when the deleted pinboard was open, the panel shows Verlauf, like Paste), reorder, colour palette. Bulk pin from multi-selection.
- Preview (Space): large floating preview above the panel for the selected item; text (scrollable, rich), image (fit, zoomable), link (page preview via LinkPresentation or an embedded WKWebView, URL editable via Edit), file (QLPreviewView; multiple files as list), colour (big swatch + HEX/RGB/HSL with copy buttons). Space/Esc closes; ←/→ moves through items while open. "Vorschau nicht verfügbar. Der Inhalt ist gespeichert und kann eingefügt werden." for unknown types.
- Edit (⌘E): editor window titled "Text bearbeiten" / "Link bearbeiten" / "Bild bearbeiten" / "Farbe bearbeiten". Text: NSTextView rich editing with toolbar Fett/Kursiv/Unterstrichen/Durchgestrichen (Writing Tools available through the system text view), Sichern/Verwerfen. Link: URL + title fields. Colour: colour picker. Image: Links drehen, Rechts drehen, Hintergrund entfernen (Vision foreground mask) / Hintergrund wiederherstellen, Text erkennen (OCR → new text item). Saved edits update the item in place (new checksum, representations rewritten).
- Rename (⌘R): inline title editing on the card; empty title resets to type name.
- New text item (⌘N): opens text editor, creates item in the current list (history or pinboard).

## 8. Settings window ("Einstellungen", ⌘,)

Tabs:
- **Allgemein**: Beim Anmelden öffnen (SMAppService.mainApp); In der Menüleiste anzeigen; Toneffekte (system sounds on copy/paste, not Paste's sounds); Verlauf behalten (Picker with confirmation when reducing); "Verlauf löschen …" (confirmation: "Verlauf wirklich löschen? Angeheftete Einträge und Pinboards bleiben erhalten. Das kann nicht rückgängig gemacht werden."); Einfügen: "In aktive App" / "In die Zwischenablage" with Accessibility status + button; Immer als reinen Text einfügen.
- **Tastenkürzel**: recorders for "Ablage öffnen" (⇧⌘V), "Nächstes Pinboard" (⌘→), "Vorheriges Pinboard" (⌘←); clear; "Auf Standard zurücksetzen" with confirmation; conflict detection (other Ablage shortcut, system/menu shortcuts where detectable).
- **Datenschutz**: Linkvorschauen laden (with note that it may open one-time links), Bei Bildschirmfreigabe anzeigen, Zugriff auf die Zwischenablage status/help.
- **Daten**: "Aus Paste importieren …" (with result summary), Datenordner im Finder zeigen, Speicherbelegung, Anzahl Einträge.
- Menu bar icon (SF Symbol, own): left-click toggles the panel; right-click menu: Ablage öffnen, Pausieren ▸ (durations) / Fortsetzen, Einstellungen …, Über Ablage, Ablage beenden. Short animation on each capture.

## 9. Import aus Paste

- Source: a Paste Core Data SQLite store (`db.sqlite`, with `.db_SUPPORT/_EXTERNAL_DATA/<uuid>` for externally stored blobs). **Never open a live Paste store in place (`~/Library/Application Support/com.wiheads.paste*/`), and never modify a backup: copy it to a scratch/test dir and work on the copy.**
- Tables of interest: `ZITEMENTITY` (ZRAWTYPE, ZTITLE, ZCREATEDAT/ZTIMESTAMP/ZUPDATEDAT as Core Data timestamps = seconds since 2001-01-01, ZIDENTIFIER, ZCHECKSUM, ZLIST, ZSOURCEAPPLICATION, ZDISPLAYORDERINPINBOARD, ZRAWPREVIEW), `ZITEMDATAENTITY.ZRAWPASTEBOARDITEMS` (the pasteboard payload – format must be reverse-engineered; may be external-storage reference), `ZLISTENTITY` (ZRAWTYPE, ZNAME, ZRAWATTRIBUTES e.g. colour), `ZAPPLICATIONENTITY` (bundle id, name, ZRAWICON, ZRAWCOLOR).
- Map: Paste history list → `inHistory`; Paste pinboards → Ablage pinboards (name, colour as close as possible, order); items keep timestamps, titles, source apps (incl. icon), all representations. Idempotent via `importSourceId` = Paste ZIDENTIFIER. Report counts per kind and anything skipped.
- Privacy: a real store is someone's real clipboard history. Don't print item contents in logs or reports beyond what is needed to debug the format (no full texts, no secrets).

## 10. Repository, build, verification

- `./build.sh` builds the release, assembles `build/Ablage.app` (Info.plist, icon `.icns` made with `iconutil`) and signs it. `./build.sh install` installs to `~/Applications/Ablage.app`, `./build.sh zip` packs an ad-hoc signed release ZIP, `./build.sh test` runs `swift test`.
- `swift test` must pass. Core logic (store, classification, de-dup, retention, search parsing, import mapping) gets unit tests with temp data dirs and named pasteboards.
- UI changes: render the affected scenes with `--snapshot` into a temporary folder and look at the PNGs in light and dark mode.
- Trial runs: use `ABLAGE_DATA_DIR` in a temporary folder, `ABLAGE_PASTEBOARD` (named pasteboard) and `ABLAGE_DISABLE_HOTKEY=1`, so real data and the general pasteboard stay untouched. Quit every instance you start.
- UI language: German. Texts short and factual, no em-dashes, no filler, no marketing tone. Button names and "oben/unten" references must match the actual UI.
- Code: Swift 6 strict concurrency clean (no warnings you introduced), small files, clear names, comments only where needed.
