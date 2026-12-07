# Ablage – Architektur

Source of truth for behaviour is `docs/SPEC.md`. This file describes how the code is organised and how to use it.
Sections 1–9: Core. Section 10: app shell and UI. Section 11: code areas and rules for changes.

## 1. Package and modules

SwiftPM only (`swift-tools-version 6.2`, Swift 6 language mode, `.macOS(.v26)`, no external dependencies).

| Target | Kind | Purpose |
|---|---|---|
| `AblageCore` | library | Data model, SQLite store, blobs, capture, paste, settings, search and OCR, link metadata, edit helpers, Paste import. Links `sqlite3`. AppKit only where capture/paste needs it (pasteboard, NSColor/NSAttributedString for classification, icons). |
| `AblageUI` | library | App shell, panel, cards, keys, search UI, pinboards, editors, preview, settings window, snapshot harness. See §10. |
| `Ablage` | executable | `main.swift`: parses the command line (`LaunchMode`) and starts the app, the snapshot run or the import. |
| `AblageCoreTests` | tests | swift-testing (`import Testing`). |
| `AblageUITests` | tests | Key table, URL scheme, command line, German texts, metrics, panel selection and paste prompt, search, pinboards, editors, preview, settings. |

`Sources/AblageCore/` layout and ownership:

| Folder | Contents | Owner |
|---|---|---|
| `Model/` | `ClipItem`, `ItemKind`, `ItemList`, `Pinboard`, `PinboardColor`, `AppInfo`, `SourceApp`, `PasteboardSnapshot`, `StoredRepresentation`, `StoreChange`, `SnapshotBuilder` | Core |
| `Store/` | `Database` (SQLite wrapper), `Schema` (migrations), `BlobStore`, `DataLocation`, `ContentPreparer`, `ItemStore` (+ extensions per topic), `ItemRows` | Core |
| `Capture/` | `PasteboardReader` (+ `PasteboardReadPlan`, `PasteboardReadSession`, `PasteboardSource`), `ContentClassifier`, `ClipboardMonitor`, `AppResolver`, `IconColor`, `ImageProcessing`, `PasteboardAccess`, `PasteboardTypes` | Core |
| `Paste/` | `PasteService`, `PasteComposer`, `PasteboardWriter`, `DirectPaste` | Core |
| `Settings/` | `Preferences`, `KeyboardShortcut`, `PauseController`, `RetentionPeriod`, `PasteMode`, `RetentionService` | Core |
| `Search/` | `SearchQuery`, `SearchEngine` (FTS + typo fallback, `run(_:)`), `SearchToken`/`DateFilter`, `SearchSuggester`, `SearchText` (match rule), `TypoTolerance`, `OCRService`, `TextRecognizer` (Vision) | search |
| `Import/` | `PasteImporting`, `PasteImporter`, `PasteStoreReader`, `PastePayloadDecoder`, `PasteContentPreparation`, `PasteImportReport` (+ `summaryLines`), `PasteStoreFixture` (tests, snapshots); format in `docs/IMPORT.md` | import |
| `Links/` | `LinkMetadataService` (scheduling, limits), `LinkMetadataFetching` + `LPLinkMetadataFetcher` (LinkPresentation), `LinkMetadata`, `LinkImageProcessing` (icon ≤ 128 px PNG, image ≤ 1200 px) | preview |
| `Edit/` | `ImageEditing` (decode, quarter turns, Vision background removal and text recognition, PNG), `ItemStore+Edit` (`setLinkTitle(_:for:)`, `LinkInput.url(from:)`) | edit |
| `AblageEnvironment.swift` | env switches | Core |

Code inside `AblageCore` may use `internal` API (`ItemStore.db`, `Database`, `ItemRows`, `ItemStore.observeReads()`, `ItemStore.notify(_:_:)`).

## 2. Build, test, toolchain quirks

```sh
swift build
ABLAGE_TEST_TMPDIR=<scratch>/testtmp swift test
```

- Command Line Tools + Swift Build: a test file that imports Foundation or AppKit loses the swift-testing macro
  plugin ("plugin for module 'TestingMacros' not found"). `Package.swift` therefore adds
  `-plugin-path /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` via `testSwiftSettings`
  (only if the directory exists). **Every new test target must use `swiftSettings: testSwiftSettings`.**
- The linker prints `ld: warning: search path '/Library/Developer/CommandLineTools/Developer/...' not found`
  for every target. This comes from the toolchain (also in an empty package), not from our code.
- Tests create temp dirs under `ABLAGE_TEST_TMPDIR` (fallback: system temp) and only use named pasteboards
  (`NSPasteboard(name:)`, released after use). Tests never write the general pasteboard and never post key events.
  Defaults in tests are path-based suites inside the temp dir (`makeDefaults()`, `makeContext()`): a named suite
  such as `UserDefaults(suiteName: "local.ablage.tests…")` leaves a plist in `~/Library/Preferences`.
- **SwiftUI `@State` does not compile with the Command Line Tools** ("external macro implementation type
  'SwiftUIMacros.StateMacro' could not be found"). Use `@ViewState` instead (`Support/ViewState.swift`,
  `typealias ViewState<Value> = SwiftUI.State<Value>`); it is the same property wrapper without the macro.
  `@Observable`, `@ObservationIgnored`, `@FocusState`, `@Bindable` and `@Environment` work as usual.
- `./build.sh` builds the release binary and assembles `build/Ablage.app` (Info.plist from `bundle/`, icon
  `icon/Ablage.icns`, ad-hoc signature). `./build.sh icon` redraws the icon with `icon/make_icon.swift`.
  `./build.sh install` copies to `~/Applications` and registers with Launch Services. `./build.sh zip` packs an
  ad-hoc signed `build/Ablage-<version>.zip` for a release, `./build.sh test` runs `swift test`.
- Snapshots: `.build/debug/Ablage --snapshot <dir> [--scene <name>] [--appearance light|dark|both]`,
  `--list-scenes` prints all scenes with their owner area. Render into a scratch dir, never into the repo.

## 3. Environment switches

| Variable | Effect |
|---|---|
| `ABLAGE_DATA_DIR=<dir>` | Data location (`DataLocation.resolve()`), else `~/Library/Application Support/Ablage/` |
| `ABLAGE_PASTEBOARD=<name>` | `AblageEnvironment.current.pasteboard()` returns `NSPasteboard(name:)` instead of `.general` |
| `ABLAGE_DISABLE_HOTKEY=1` | `AblageEnvironment.current.hotKeysDisabled == true`; the shell must not register hot keys |
| `ABLAGE_DOCK_ICON=1` | Activation policy `.regular` instead of `.accessory` (Dock icon), so screen tools that only drive approved apps can be given Ablage for live tests (`open -a Ablage --env ABLAGE_DOCK_ICON=1`) |
| `ABLAGE_TEST_TMPDIR=<dir>` | Tests only: root for temp data dirs |
| `ABLAGE_PASTE_STORE_COPY=<copy>/db.sqlite` | Tests only: enables `PasteImportStoreCopyTests` on a copy of a real Paste store (never the original) |
| `ABLAGE_NETWORK_TEST=1` | Tests only: runs `Link metadata (network)` against a real public URL |
| `ABLAGE_LIVE_WINDOW_TESTS=1` | Tests only: runs the live editor window tests (window shown briefly, never key); `ABLAGE_LIVE_CAPTURE_DIR=<dir>` saves captures |

```swift
let env = AblageEnvironment.current
let store = try ItemStore(environment: env)      // DataLocation.resolve(environment: env)
let pasteboard = env.pasteboard()                // monitor and paste use the same pasteboard
```

Data dir layout: `ablage.sqlite` (+ `-wal`, `-shm`), `blobs/<2 hex>/<sha256>`, `ablage.lock`. The root is created
with mode 0700. Every open `ItemStore` holds a shared `flock` on `ablage.lock`; `DataLocation.isInUse()` tells
another process that the data dir is in use (the command line import refuses to write then, exit code 4).

## 4. Threading model

- `ItemStore`, `ClipboardMonitor`, `PasteService`, `AppResolver`, `SearchEngine`, `Preferences`, `PauseController`,
  `RetentionService`, `PasteboardWriter` are `@MainActor`. Use them directly from SwiftUI.
- SQLite runs on the main actor through one connection (WAL, `busy_timeout` 5 s, foreign keys on, incremental
  auto-vacuum, `journal_size_limit` 4 MB, statement cache of the 64 most recently used statements). Lists of ids
  are bound as one JSON array (`IN (SELECT value FROM json_each(?))`), so the SQL text does not depend on the count.
  Reads are paged and fast (10 000 items: first page ≈ 0.2 ms, FTS search ≈ 6 ms, all ids ≈ 3 ms and index-only).
- Deleting only changes list membership in one statement (10 000 items with 2 KB text each: ⌘A + ⌫ ≈ 170 ms,
  ⌘Z ≈ 210 ms, retention or "Verlauf löschen" < 100 ms in the debug build). Rows in no list are removed later by
  the sweep: on the main actor, 100 rows per transaction with a short pause between steps (longest step ≈ 25 ms),
  then their blob files, then an incremental vacuum in steps.
- Off the main actor:
  - `PasteboardReader.read(_:expecting:)` reads one pasteboard generation on GCD workers
    (`PasteboardReadSession`), in `PasteboardReadPlan` order: first the content types of every item (marker, file
    URL, colour, UTF-8 text, URL; else the best image, rich text or UTF-16 text; all types for unknown content),
    then the other types, common ones first across all items. Content is waited for while the pasteboard keeps the
    copy, up to `contentTimeout` (60 s), then `.timedOut`. The other types share `timeout` (3 s); one that takes
    longer than `typeTimeout` (1 s) is skipped and a fresh worker goes on (at most 3 stuck workers per read).
    When the pasteboard changes, the read ends at once with what it has (snapshot marked partial). UTF-16 text
    types are not read when the item has UTF-8 text (macOS derives them again on paste), and the Universal
    Clipboard flag only sets `snapshot.isRemote`. Limits: 128 MB per representation, 256 MB total.
    `PasteboardSource` abstracts `NSPasteboard` (`SystemPasteboardSource`); tests use `ScriptedPasteboard`.
  - `ContentPreparer.prepare(_:)` (`@concurrent`): classification, sha256, blob writes, thumbnail.
  - App icon scaling/colour (`AppResolver.process`), blob GC scan, blob size for stats.
- `ItemStore.insert(_ snapshot:options:) async` and `replaceContent(of:with:) async` await the preparer off the main
  actor, then write the rows on the main actor.
- `BlobStore`, `ContentClassifier`, `ImageProcessing`, `IconColor`, `PasteComposer` are thread-safe / pure.
  `BlobStore` serialises "reuse an existing file" and "delete a file" with a lock, and keeps leases: the preparer
  writes blobs with `lease: true`, `insert`/`replaceContent` release them after the row is committed
  (`PreparedContent.leases`). A leased file is never deleted.

## 5. Change notification

Two mechanisms, both always fire:

1. **Observation:** `ItemStore` is `@Observable`. `revision: Int` increments on every change. Every read method
   (`items(in:)`, `count(in:)`, `item(_:)`, `itemIDs(in:)`, `apps()`, `SearchEngine.search`, …) reads `revision`
   internally, so a SwiftUI `body` (or `withObservationTracking`) that calls them re-evaluates after any change.
   `pinboards: [Pinboard]` and `canUndoDeletion` are observable stored properties.
2. **AsyncStream:** `store.changes()` returns a new `AsyncStream<StoreChange>` per subscriber
   (buffer: newest 256). `StoreChange.kind`: `.inserted`, `.bumped`, `.updated`, `.removed`, `.membership`,
   `.restored`, `.pinboards`, `.apps`, `.bulk`; `itemIDs` lists affected items (empty for `.pinboards`, `.apps`, `.bulk`).

```swift
Task { @MainActor in
    for await change in store.changes() where change.kind == .inserted {
        for item in store.items(change.itemIDs) where item.kind == .image { /* OCR */ }
    }
}
```

`ClipboardMonitor.onCapture: ((InsertResult) -> Void)?` fires after each foreign copy (new or de-duplicated):
use it for the menu bar animation, sound, and "select the new first item".

## 6. Schema (v2)

Migrations: `schema_migrations(version, applied_at)`; `Schema.migrations` is append-only. Timestamps are REAL
seconds since 1970. UUIDs are uppercase strings.

```
items            seq INTEGER PK (rowid, FTS key), id TEXT UNIQUE, kind, title, text, is_rich_text,
                 url, link_title, link_icon_ref, link_image_ref, link_fetched_at, color,
                 file_urls (absolute URL strings, one per line), file_names (one per line),
                 image_width, image_height, thumbnail_ref, char_count, byte_size, checksum,
                 app_bundle_id, app_name, created_at, last_copied_at, updated_at,
                 ocr_text (NULL = not run, '' = nothing found), in_history,
                 pinboard_id → pinboards(id), pinboard_order, import_source_id UNIQUE
representations  (item_id → items(id) ON DELETE CASCADE, item_index, position) PK, type, size,
                 data BLOB (inline, ≤ 16 KB) | blob_ref TEXT (sha256)
pinboards        id PK, name, color (PinboardColor raw value), sort_order, created_at, import_source_id UNIQUE
apps             bundle_id PK, name, icon_png BLOB (128 px), header_color (#RRGGBB or NULL), updated_at
items_fts        FTS5 external content on items(seq): title, text, link_title, url, file_names, app_name,
                 ocr_text; tokenize 'unicode61 remove_diacritics 2'; kept in sync by triggers
                 (insert, delete, update of those columns only)
```

Indexes: `items(in_history, last_copied_at, seq, id)` (covering: the id list of Verlauf reads only the index),
`items(pinboard_id, pinboard_order)`, `items(checksum)`, `items(last_copied_at)`, `items(kind, last_copied_at)`,
`items(app_bundle_id)`, `representations(blob_ref)`, partial indexes on `thumbnail_ref`, `link_icon_ref`,
`link_image_ref` (blob GC reads only indexes) and `items_orphans(seq) WHERE in_history = 0 AND pinboard_id IS NULL`
(sweep). v2 added the covering and partial indexes. Files created before v2 are converted to incremental
auto-vacuum once at start (`VACUUM`).

A row that is in no list (`in_history = 0 AND pinboard_id IS NULL`) is a deleted item waiting for the sweep. Every
read of single items filters with `ItemRows.live` (`item(_:)`, `items(_:)`, search, OCR and link backfill, apps,
stats); the list queries only see rows in that list anyway.

Blob refs (`thumbnail_ref`, `link_*_ref`, `representations.blob_ref`) are sha256 hex names of files in `blobs/`.

## 7. Semantics implemented (SPEC §3)

- **Kinds** (`ContentClassifier.classify`), precedence: file URLs → archived NSColor → non-empty plain text
  (hex colour rule → single http(s)/mailto URL → `public.url` type with a one-line text → text) → image data
  (PNG, TIFF, JPEG, HEIC, GIF, WebP, BMP, PDF) → `public.url` → RTF/RTFD/HTML (text extracted) → unknown
  (text with empty preview; card shows "Vorschau nicht verfügbar"). Text plus image data (Word, Keynote) is text.
  Colour rule: exactly 6 ASCII hex digits, with `#` or at least one A–F letter; `123456`, `#FFF`, `rgb()` stay text.
- **Several pasteboard items** (Photos, apps that write one item per object): text, search text, character
  count and plain-text paste use the texts of all items, joined with newlines; image checksums cover every image.
- **Checksum** (de-dup): sha256 of kind + normalised content: text = plain text of all items (formatting ignored),
  link = URL, colour = `#RRGGBB`, file = paths, image = sha256 of the preferred image representation (several
  images: one sha256 per item, joined), unknown = all raw data. Single-item checksums are unchanged.
- **De-dup**: same checksum as any existing item → no new item; `lastCopiedAt` = max(old, new), `inHistory = true`,
  pinned if `InsertOptions.pinboardID` is set. Result `.bumped(item)`. Deleted items do not count: copying deleted
  content again creates a new item. A re-copy behaves like new content
  (Paste 6.6.7/7.1, `ItemStore+Recopy`): the item takes the representations, rich-text flag, text and source app
  of the newest copy (a copy without app keeps the old app) and gets a new `updatedAt`. Not for imports, copies
  older than the item, and pinned items: those keep their content and app.
- **Own writes**: `PasteboardWriter` adds `local.ablage.item-id` (ids, one per line) to the first pasteboard item.
  The monitor reads only that marker and calls `store.bump(ids)` (front of history, first id first). If none of
  the ids exists any more (deleted items included), the copy is captured normally without the marker. Plain-text
  writes carry the marker too.
- **History order**: `last_copied_at DESC, seq DESC`. **Pinboard order**: `pinboard_order ASC`; newly pinned items
  go to the front in the given order.
- **Pin** keeps `inHistory`; pinning into another pinboard moves the item; pinning again into the same pinboard
  keeps its place; deleted items are skipped. **Unpin** ("Vom Pinboard lösen") puts the item into the history: an
  item that is still in the history keeps its place, a pinned-only item goes to the front (first id first), so
  retention does not delete it right away because of its old copy date.
- **Delete** `delete(ids, from:)` (Paste semantics, ⌫ acts on the list in view): `.history` → items leave the
  history, pinned ones stay on their pinboard; `.pinboard(id)` → items leave that pinboard, items also in the
  history stay there; `nil` (search results) → items leave every list. An item in no list is deleted (see
  Schema). Returns `DeletionUndo` (membership only, no content) and pushes it on an undo stack.
- **Undo** `undoLastDeletion()` / `undo(token)`: puts the membership back and keeps membership gained since. If the
  same content was copied again as a new item meanwhile, the deleted item is merged into it (membership, title)
  instead of coming back as a duplicate. Items whose pinboard was deleted return to the history. The stack keeps
  the last 20 deletions for at most 1 hour (`undoLimit`, `undoLifetime`); `eraseHistory()` and
  `clearUndoHistory()` empty it. Deleted items no token refers to any more are removed by the sweep (rows, then
  their blob files at once, then incremental vacuum and a WAL checkpoint after large deletions).
- **Delete pinboard**: deletes its items with `inHistory = false`, unpins the others; not undoable.
- **Retention / erase history**: `purgeHistory(olderThan:)` / `eraseHistory()` take unpinned history rows out of
  every list (the sweep removes them) and only clear `inHistory` on pinned rows. Pinboards are never touched.
  Imported Paste items keep their dates, so items older than the retention period are removed at the next pass
  (accepted, see README "Bekannte Grenzen"); Paste's own "Keep History" value is read but not applied.
- **Blob GC**: `collectGarbage(gracePeriod: 600)` first expires undo tokens and waits for the sweep, then deletes
  blob files not referenced by any row and older than the grace period (protects files another process may be
  about to reference; leased files are always kept). Also deletes temp files of interrupted writes
  (`.<sha256>.<uuid>.tmp`) older than 1 hour; `totalSize()` counts them. Runs after each retention pass.
- **Transactions**: nested calls use savepoints; a failed `COMMIT`/`RELEASE` rolls back and leaves the connection
  usable. Text is bound and read with its byte length, so text with U+0000 is stored and indexed in full.

## 8. Public API by task

### Store setup
```swift
let store = try ItemStore(location: DataLocation.resolve())   // or ItemStore(environment: .current)
store.schemaVersion           // 2
```

### Lists (panel)
```swift
let page = store.items(in: .history, offset: 0, limit: 100)   // [ClipItem], newest first
let pinned = store.items(in: .pinboard(board.id))              // user order
store.count(in: .history)
store.itemIDs(in: list)                     // all ids in display order (⌘A, keyboard navigation)
store.position(of: id, in: list)            // index for ⌘G / scroll-to
store.item(id); store.items([id1, id2])     // by id, order kept
store.pinboards                             // [Pinboard] in tab order (observable)
store.app(bundleID)                         // AppInfo: name, iconPNG, headerColorHex (cached)
store.thumbnailData(of: item)               // PNG ≤ 512 px for image cards
store.primaryImage(of: id)                  // (type, data) full size, for preview/edit
store.plainText(of: item)                   // full text (ClipItem.text is capped at 100 000 chars)
store.snapshot(of: id)                      // PasteboardSnapshot with every stored type (drag & drop, share)
item.displayTitle                           // title or "Text"/"Link"/"Bild"/"Datei"/"Farbe"
```
`ClipItem` fields: see `Model/ClipItem.swift` (kind, title, text, isRichText, url, linkTitle, linkIconRef,
linkImageRef, linkFetchedAt, colorHex, fileURLs, imageSize, thumbnailRef, charCount, byteSize, checksum, sourceApp,
createdAt, lastCopiedAt, updatedAt, ocrText, inHistory, pinboardID, pinboardOrder, importSourceID).

### Capture
```swift
let pause = PauseController()                                   // UserDefaults.standard
let monitor = ClipboardMonitor(pasteboard: env.pasteboard(), store: store, pauseController: pause)
monitor.onCapture = { result in /* animate menu bar, sound, select result.item if panel open */ }
monitor.start()               // polls every 0.25 s; stop() to end
monitor.accessState           // PasteboardAccessState: .allowed/.notDetermined/.ask/.denied (observable)
monitor.accessState.needsUserAction   // show the "Zugriff auf die Zwischenablage" hint
await monitor.captureOnce()   // user-initiated read, e.g. button in the hint (triggers the system alert)
```
Capture runs only for `.allowed` and `.notDetermined` (the first read lists Ablage in System Settings).
In `.ask`/`.denied` nothing is read automatically. Named pasteboards are always `.allowed`.
The source app is `NSWorkspace.frontmostApplication` when the change is seen (`sourceAppProvider` replaceable).
Every change is read as soon as it is seen, in parallel to earlier reads, and stored in the order seen with its
own source app; a read only ever stores data of its own generation.
Universal Clipboard content (`com.apple.is-remote-clipboard`) has no source app. When it expires, macOS puts the
previous local copy back; the monitor does not count that as a copy (the first local change after remote content
that equals the last local copy before it is ignored).
App icons and header colours are filled in by `AppResolver.ensureInfo(for:)` after the first capture of an app.

### New item, edit, rename
```swift
try await store.insert(SnapshotBuilder.text("Neu"), options: InsertOptions(source: nil))          // ⌘N in Verlauf
try await store.insert(SnapshotBuilder.richText(attr), options: InsertOptions(inHistory: false, pinboardID: id)) // ⌘N in a pinboard
try await store.replaceContent(of: id, with: SnapshotBuilder.richText(edited))   // Text bearbeiten → Sichern
try await store.replaceContent(of: id, with: SnapshotBuilder.link(url, title: t))
try await store.replaceContent(of: id, with: SnapshotBuilder.color(hex: "#FF8800")!)
try await store.replaceContent(of: id, with: SnapshotBuilder.image(pngData, type: .png))
try store.setTitle("Rechnung", for: id)   // nil or blank resets to the type name
try store.setLinkTitle("Seite", for: id)  // Link bearbeiten; nil or blank removes it, keeps the fetch state
```
`replaceContent` re-classifies (kind may change), recomputes checksum/text/thumbnail, rewrites all
representations, keeps id/title/membership/timestamps (except `updatedAt`), resets OCR, resets link metadata when
the URL changes.

### Pinboards
```swift
let board = try store.createPinboard(name: "Arbeit", color: .blue)
try store.updatePinboard(board.id, name: "Projekt", color: .green)
try store.deletePinboard(board.id)
try store.reorderPinboards([id3, id1, id2]); try store.movePinboard(id, to: 0)
try store.pin(selectedIDs, to: board.id)      // bulk pin, Paste semantics
try store.unpin(selectedIDs)
try store.moveItems(dragged, in: board.id, to: destinationOffset)   // SwiftUI onMove semantics
try store.reorderItems(in: board.id, orderedIDs: ids)
PinboardColor.allCases                         // red, orange, yellow, green, teal, blue, purple, pink, gray
// UI: `nsColor` = system colours, pink an own rose (#FF8DBB / dark #FF99C4): systemPink looked like systemRed
PinboardColor.suggested(forIndex: store.pinboards.count)
```

### Delete and undo
```swift
try store.delete(selectedIDs, from: currentList)   // ⌫
try store.undoLastDeletion()                      // ⌘Z; store.canUndoDeletion for menu state
try store.undo(token)                             // explicit token
store.clearUndoHistory()                          // deleted items are then removed for good
await store.waitForSweep()                        // tests; collectGarbage() waits too
```

### Paste
```swift
let paster = PasteService(store: store, pasteboard: env.pasteboard())
paster.copy(ids, plainText: false)                              // ⌘C
// After hiding the panel:
let outcome = await paster.paste(ids, plainText: prefs.alwaysPlainText || shiftReturn, mode: prefs.pasteMode)
switch outcome {
case .pasted, .copied: break
case .needsAccessibility: /* prompt "Direkt in <App> einfügen?" unless prefs.accessibilityPromptSuppressed */
case .failed: NSSound.beep()
}
DirectPaste.isTrusted; DirectPaste.requestTrust(prompt: true); DirectPaste.accessibilitySettingsURL
```
`ids` in selection/visual order. Several items: text, links and colours are joined with `\n` into one pasteboard
item (RTF joined too when one part is rich and plain text is not forced); images and files become separate
pasteboard items. Plain text affects only text, link and colour items; a link keeps the text as copied (no
percent-encoding of umlauts). Content of an unknown type (no plain text) keeps its own types, also as plain text,
and becomes its own pasteboard item when several items are pasted. Never uses `currentHostOnly`.
`DirectPaste.postCommandV()` sends ⌘V with only the command flag (held ⇧/⌥/⌃ are ignored).
`PasteService.postKeystroke` / `isAccessibilityTrusted` are replaceable for tests.

### Search
```swift
let engine = SearchEngine(store: store)
let result = engine.run(SearchQuery(text: "meeting", kinds: [.link], appBundleIDs: ["com.apple.mail"],
                                    pinboardIDs: [], dateRange: start..<end))
result.ids; result.highlightTerms; result.isApproximate     // all matches in display order
engine.search(query, offset: 0, limit: 100); engine.count(query)   // exact matches only
let query = SearchQuery(text: "meeting", tokens: [.app(bundleID: "com.apple.mail", name: "Mail"), .kind(.link), .date(.thisWeek)])
SearchSuggester.suggestions(for: "mail li", tokens: [], source: SuggestionSource(apps: engine.filterApps(), pinboards: store.pinboards))
SearchSuggester.completedToken(for: "mail ", tokens: [], source: source)   // finished word → token, or nil
SearchText.matchRanges(of: terms, in: text)                    // highlight rule: word starts, case/diacritics ignored
```
All words must match as prefixes (`"wor"*`), diacritics ignored (`muller` finds `Müller`), across history and all
pinboards, newest first. Date filter uses `lastCopiedAt`. Tokens of one category combine with OR, categories with
AND, one date token at a time (`DateFilter`: Heute, Gestern, Diese Woche, Letzte Woche, Dieser Monat, Letzter Monat;
weeks start on Monday). When the exact query finds nothing, each word of 4+ characters is widened to index words
within 1 (4–6 characters) or 2 (7+) edits (optimal string alignment) or to index words it starts with one typo
(5+ characters); the vocabulary comes from a temp `fts5vocab` table, read per first letter and cached per store
revision (no schema change). 10 000 items: every query < 10 ms in the debug build (tests print the times).

`OCRService.start()` recognises every image with `ocr_text IS NULL` (backfill, newest first), then follows store
changes (new or edited images). Vision `RecognizeTextRequest` (accurate, de-DE + en-US, language correction) runs
off the main actor, one image at a time; no text or an unreadable image stores `""`.

UI (`AblageUI/Search/`): `SearchController` (text, tokens, suggestions, filter browser, keys), `SearchFieldView`
(tokens as chips with ×, ⌫ in the empty field removes the last one), `SearchOverlays` (suggestion list and filter
browser drawn inside the panel, hooked into `PanelView`), `FilterBrowser`, `FilterButton`, `OCRMatchSnippet` (image
cards show the matching recognised text), `FileNameMatchSnippet` (matching file names on cards with several files and
on compact cards; a single file shows the match in its footer via `Highlighter.footer(for:terms:)`). Keys in the field: ↓/↑ choose a suggestion or filter entry (↓ without
popup goes to the results), ↩ takes the chosen one (else results), Tab takes the first suggestion (in the browser:
next section; else field ↔ results), ⌥Tab / ⇧Tab (`SearchKey.backTab`) previous section in the browser, else field ↔
results without taking a suggestion, Esc closes browser, then suggestions, then the search. ⌘F while searching
toggles the browser wherever the focus is. A click on a card calls `leaveField()`: popup and browser close, nothing
chosen with ↓ is taken.
A typed space that finishes a filter word (`SearchSuggester.completedToken`) turns it into a token one main-actor turn
later (`typingSettled()` in tests): changed inside the SwiftUI field's own binding update, the field kept showing the
word (opt-in check of the real field: `SearchFieldLiveTests`, offscreen window, `ABLAGE_LIVE_WINDOW_TESTS=1`). Letters typed after the space before that turn stay behind the token. ⌫ right after
turns the token back into the words, which then stay text; Esc on the suggestions keeps the word as text too. While an input method
composes text (pinyin, dead keys) these keys stay with the field.

### Settings, pause, retention
```swift
let prefs = Preferences()            // or Preferences(defaults: UserDefaults(suiteName: "…")!)
prefs.retention / .pasteMode / .alwaysPlainText / .launchAtLogin / .showInMenuBar / .soundEffects
prefs.linkPreviews / .showDuringScreenSharing / .panelHeight / .lastList / .accessibilityPromptSuppressed
prefs.openPanelShortcut / .nextListShortcut / .previousListShortcut   // KeyboardShortcut?, nil = cleared
prefs.shortcut(for: .openPanel); prefs.setShortcut(s, for: .nextList); prefs.resetShortcutsToDefaults()
prefs.action(using: shortcut, except: .openPanel)                       // conflict check between Ablage shortcuts
shortcut.displayString ("⇧⌘V"), shortcut.carbonModifiers, shortcut.matches(event)

pause.pause(for: .oneHour); pause.resume(); pause.isPaused; pause.statusText()   // "Pausiert bis 14:30"
PauseDuration.allCases            // 15 Minuten, 1 Stunde, 8 Stunden, Bis morgen (00:00), Bis zur Fortsetzung

let retention = RetentionService(store: store, preferences: prefs)
retention.start()                                  // now + hourly, then blob GC
retention.itemsAffected(by: newPeriod)             // > 0 → ask before lowering
try store.eraseHistory()                           // "Verlauf löschen …"
await store.stats()                                // StoreStats: counts, contentBytes, databaseBytes, blobBytes
```
Defaults: retention 1 Monat, paste mode "In aktive App", plain text off, launch at login off (flag only, the shell
registers `SMAppService`), menu bar icon on, sounds off, link previews on, show during screen sharing off,
shortcuts ⇧⌘V / ⌘→ / ⌘←, panel height 300 pt, last list Verlauf. UserDefaults keys are in `Preferences.Key`.

### Hooks for OCR, link previews, import and search
- OCR: `store.itemsNeedingOCR(limit:)`, `store.setOCRText(_:for:)` (searchable immediately), `store.primaryImage(of:)`.
- Link previews: `store.itemsNeedingLinkMetadata(limit:)`, `store.setLinkMetadata(for:title:iconData:imageData:)`
  (marks the fetch as done even with all nil), `prefs.linkPreviews`.
- Import: `try await PasteImporter(onProgress: { done, total in … }).importStore(at: url, into: store, dryRun: false)`
  on the main actor; `url` is `db.sqlite` or its folder. The importer copies the SQLite file into a temp folder,
  opens only the copy read-only and only reads `_EXTERNAL_DATA`. Idempotent via `importSourceID` = Paste
  `ZIDENTIFIER`; the dry run writes nothing. `PasteImportReport` holds counts and pinboard names only
  (`summaryLines` in German). Format, mapping and verification: `docs/IMPORT.md`.
- Search: `SearchEngine.sql(for:select:)` builds the WHERE clause; FTS table `items_fts`; `SearchEngine.ids(_:)`
  returns all matching ids in display order including the typo fallback (the panel loads items lazily by id).
- OCR: `OCRService(store:)` is started and stopped by the shell (`AblageApp`).
- Link previews: `LinkMetadataService(store:preferences:fetcher:)` is started by the shell. New and re-copied
  links are fetched 3 s after the change, edited URLs too (`replaceContent` resets the metadata; an edit while
  the old URL is being fetched cancels that fetch); links inserted or restored with a copy date older than 24 h
  (Paste import, undo) and links on start older than 24 h wait for an on-demand fetch. Only http(s), timeout
  15 s (holds even when the fetch ignores cancellation: fetch and timer race in unstructured tasks, the loser is
  not awaited; `LPLinkMetadataFetcher` image loads end on cancellation), at most 2 at once, a failure is stored
  as done (no automatic retry). Turning `prefs.linkPreviews` off cancels everything; turning it on stores the
  moment (`linkPreviewsEnabledAt`, defaults key `linkPreviewsEnabledAt`): links copied before it (while off,
  or pending when it was turned off) are never fetched automatically, also not on a later start, only on
  demand (one-time links). `refresh(_:)` (manual reload),
  `fetchIfNeeded(_:)` (preview; retries an empty result after 1 h), `backfill(limit:)` (e.g. imported links),
  `isBusy`, `waitUntilIdle()`. Tests inject a stub fetcher (`StubLinkFetcher` in `LinkMetadataTests`).
- `PasteboardAccess.privacySettingsURL` opens Datenschutz & Sicherheit > Aus anderen Apps einsetzen
  (`?Privacy_Pasteboard`).

## 9. Known limits of the Core

- The macOS pasteboard privacy alert (`.notDetermined`) has no automated test.
- The monitor polls `changeCount` every 0.25 s: of two copies within one interval only the second is seen.
  Content that a slow app delivers lazily is waited for up to 60 s while nothing new is copied; other types of a
  slow app are skipped after 1 s each, 3 s in total (snapshot partial, the item keeps its content).
- The Universal Clipboard restore rule is covered by unit tests.
- Direct paste (`postCommandV`) is covered only by event construction tests; posting needs Accessibility.
- `PasteboardTypes.isImageType` uses `UTType` conformance; exotic app-specific image types count as unknown.
- List membership lives in the `items` row next to the text, so deleting or restoring thousands of items still
  rewrites their rows on the main actor in one statement (10 000 items ≈ 0.2 s). Only the removal of the rows,
  files and free pages is spread out by the sweep.
- Undo keeps deleted items for at most 1 hour and 20 deletions. Quitting Ablage ends undo; the next start removes
  the rows still waiting.

## 10. App shell and UI (`AblageUI`)

### Start and wiring
- `main.swift` → `LaunchMode.parse` → `.app` (`AppDelegate.runApp()`), `.snapshot` (`SnapshotRunner.run`),
  `.importPaste` (`CommandLineRunner.importPaste`: exit 0 ok, 1 file missing, 2 import failed, 3 finished with
  per-item errors, 4 the data dir is in use by a running Ablage (only without `--dry-run`); prints
  `PasteImportReport.summaryLines`, counts only), `.listScenes`, `.help`, `.invalid` (exit 2).
- `AppDelegate`: accessory app (`LSUIElement`), `AppContext.live()`, creates `AblageApp`, handles
  `application(_:open:)` URLs (also those that arrive before launch finished), reopen → Einstellungen.
  `applicationShouldTerminate` (⌘Q, "Ablage beenden", logging out): an open editor with unsaved changes comes to
  the front and asks "Änderungen sichern?" first (`EditController.terminationReply`, `.terminateLater`).
  Sichern or Verwerfen quit, Abbrechen or a failed save keep Ablage running.
- `AppContext`: environment, `ItemStore`, `Preferences`, `PauseController`, `PasteService`, `ClipboardMonitor`
  (nil in snapshots), `SoundEffects`, `CardImageCache`, `isSnapshot`, clock `now`. With `ABLAGE_DATA_DIR` the
  settings live in `<dir>/preferences.plist` (path-based `UserDefaults` suite), else in the `local.ablage` domain.
- `AblageApp` (implements `PanelHost`): starts store change observation, retention, `LinkMetadataService`,
  `OCRService`, the monitor (capture → `PanelModel.didCapture`, status item bounce, copy sound), status item,
  hot keys, URL commands. Live preference observation (`withObservationTracking`): menu bar icon, open-panel
  shortcut (re-registers the hot key), screen sharing (`sharingType` of the panel, an open editor and an open
  preview, `Preferences.windowSharingType`), pause state (icon + indicator).
- The hidden main menu (`MainMenu`) has no visible menu bar, but its key equivalents (⌘Q, ⌘,, ⌘W, ⌘H) fire also
  while Ablage is inactive, as long as one of its windows (panel, editor) is key.
- `HotKeyCenter`: Carbon `RegisterEventHotKey`, signature `ABLG`. Only `HotKeyCenter.globalActions`
  (`.openPanel`) are global; ⌘←/⌘→ are panel keys. `problems` holds what can be detected: `.notRegistered`
  (`RegisterEventHotKey` failed, which only happens inside this process or for invalid keys) and `.usedBySystem`
  (an enabled shortcut from `CopySymbolicHotKeys` or a reserved one). `failureMessage(for:)` words it; the status
  menu and the Tastenkürzel tab show it. Another app holding the same combination (Paste with ⇧⌘V) is not
  detectable: `RegisterEventHotKey` succeeds in both processes (checked with two processes).
  `KnownHotKeyApps` only tells whether Paste runs; the Tastenkürzel tab then shows a warning.
  `suspend()` keeps `problems`. `ABLAGE_DISABLE_HOTKEY=1` skips registration.
- `URLCommand`: `ablage://show[?list=history|<Pinboard>]`, `ablage://hide`, `ablage://search?q=…`,
  `ablage://settings[?tab=allgemein|tastenkürzel|datenschutz|daten]`.
- `StatusItemController`: SF Symbol `tray.full` (paused: `pause.circle`), left click toggles the panel,
  right click / ctrl-click opens the menu (Ablage öffnen, Pausieren ▸, Fortsetzen, Einstellungen …, Über Ablage,
  Ablage beenden), bounce on capture.

### Panel
- `PanelWindowController`: `AblagePanel` (borderless, `.nonactivatingPanel`, can become key, floating, all Spaces
  and full-screen apps). Content: `NSGlassEffectView` → container (`PanelKeyView` + `NSHostingView(PanelView)`).
  Full width of the screen under the mouse, bottom of the visible frame, `PanelMetrics.screenMargin` margin.
  Height from `prefs.panelHeight`, clamped to `minimumPanelHeight … 60 % of the visible height`.
  Entrance (`PanelSlideIn.swift`): the panel starts a fifth of its height (40 … 90 pt) below its place and moves
  up on a damped spring (damping 0.75, 24 rad/s; about 80 % of the way after 0.1 s, ~3 % overshoot, snaps after
  0.32 s), fading in over 0.1 s. `PanelSlideAnimator` drives it with the window's display link and only moves the
  origin. Reduce Motion: 0.08 s fade in place.
  Hides on Esc, the open-panel shortcut, clicks in other apps (global mouse monitor) and when another app
  activates. Ablage never activates, so the previous app stays frontmost and receives the paste.
- Keys: a local `keyDown` monitor for the panel window → `PanelKeyRouter.command(...)` (pure, unit-tested)
  → `PanelModel.perform(_:)`. The fixed letter keys (⌘A/C/E/F/G/N/O/R/T/Z, text editing ⌘V/⌘X) follow the letter
  of the current layout: `command(for: event, ...)` passes `layoutKeyCode` =
  `KeyboardLayout.current.usKeyCode(for:)`, so ⌘Z on QWERTZ is the key labelled Z (`kVK_ANSI_Y`). The configurable
  shortcuts (Ablage öffnen, nächste/vorherige Liste) stay positional like the recorder and the Carbon hot key.
  `ShortcutValidator.panelCommandName(for:layout:)` translates the same way. Focus decides the table: `.none` (card strip, full SPEC §5 table, printable text
  starts a search), `.search` (text editing keys stay in the field; ↩ goes to the results, ↑/↓/⌫ become `.searchKey`
  for suggestions, filter browser and tokens), `.other`
  (rename field: only Esc and text editing). `PanelKeyView` is first responder when no field is focused;
  `PanelModel.focusStrip()` returns the focus to it.
  While the focused field has marked text (dead key ´, pinyin) plain keys, Esc included, belong to the input
  method (`PanelKeyContext.hasMarkedText`). Held keys: only moving, typing, undo and list switching repeat
  (`PanelKeyRouter.acceptsRepeat`); other repeats are swallowed, so a held ⌫ deletes one item and a held Space
  does not toggle the preview. The same check runs for keys routed back from the preview window.
- `PanelModel` (`@Observable`): `list`, `ids` (all ids of the list or of the search), `items` (loaded lazily in
  pages of 60 via `ensureLoaded(index:)`), `selection`, `cursor`, `prompt`, `scrollTarget`, `targetApp`.
  `items` is a window: at most `maxLoadedPages` (6) pages stay loaded, the least recently used page goes first,
  a reload re-reads only those pages (where their items are now) and hiding keeps only the first page.
  `selectedItems` reads items outside the window for the call only (⌘A, ⌘O, Space); the preview keeps its items
  while the selection stays the same. `now` is the one clock for relative times on cards and in the preview,
  updated every `clockInterval` (10 s) while the panel is visible.
  Selection API: `click(_:mode:)`, `move(by:extend:)`, `selectFirst/Last/All`, `select(_:leading:)`,
  `orderedSelection` (display order = paste order). Lists: `show(list:select:)`, `reveal(_:in:)`.
  Actions (`PanelModel+Actions`): paste (Accessibility prompt first when needed), copy, open, open with,
  reveal in Finder, delete (asks for more than one item), undo, duplicate, pause, share.
- Prompts are drawn inside the panel (`PanelPromptView`), not as system alerts: delete confirmation and
  "Direkt in <App> einfügen?" (Bedienungshilfen erlauben / Nicht jetzt, in die Zwischenablage kopieren /
  Nicht mehr fragen). Low panels get a one-row layout (`ViewThatFits`), so every button stays reachable down to
  `minimumPanelHeight`. A new prompt takes the keyboard (`prompt` didSet: search field unfocused, strip
  focused), so ↩ and Esc answer it and letters do not reach a field behind it.
  `AccessHintBanner` shows when pasteboard access is denied or set to "ask".
- `PanelView`: toolbar slots (search field left; pinboard tabs + "+" centred; pause indicator + filter button
  right), optional banner, `CardStripView` (lazy horizontal strip, `ScrollPosition`), `ResizeHandle` on the top
  edge (drag to resize, height persisted at the end). Below `PanelMetrics.compactThreshold` (230 pt) the compact
  layout is used (one-line header, no footer, landscape cards). The compact header gives the title priority: the
  short time ("Jetzt", "5 Min.", `GermanFormat.shortRelativeTime`) shows only when the title keeps at least
  `CardHeader.minimumCompactTitleWidth`. Each card in the strip carries half the gap as margin, so a card scrolled
  into view keeps its selection outline; the first and last card scroll to the strip ends (`StripScroll`), which
  keeps the full side padding.
- Cards (`Cards/`): `CardView` (header with title or kind, relative time, app icon; header colour from the
  source app's icon colour; body per kind; footer per `GermanFormat.footer(for:)`, for content of an unknown type
  its size instead of "0 Zeichen"; pinboard dot on compact cards, text and link bodies keep 8 pt clear of it;
  selection outline). `CardInteraction` is an AppKit overlay for click, ⌘/⇧-click, double-click paste, title-click
  rename, context menu (`CardMenuBuilder`) and dragging out (`DragPasteboard`: all representations, images
  also as file, ids as `local.ablage.item-ids` for drops on tabs). `CardImageCache` loads blobs, app icons,
  QuickLook thumbnails and rich text previews off the main thread.

### Pinboards (`Pinboards/`)
- `PinboardController` (`model.pinboards`): sheets `draft` ("Neues Pinboard" / "Pinboard bearbeiten"),
  `pendingDeletion` (delete question), inline tab rename `renamingID`, drag state `tabDrag` / `dropTarget` /
  `insertion`. `isModal` (sheet or delete question open), `capturesTextInput` (sheet or rename field).
  `confirmDelete()` shows Verlauf when the deleted pinboard was open (Paste 7.0.2 does the same).
- `PinboardTabsView` + `PinboardTabInteraction` (AppKit overlay per tab: click, double-click rename, context menu,
  tab reorder by drag, drop target for `local.ablage.item-ids`). `PinboardOverlay` draws sheets and the delete
  question inside the panel. `PinboardReorder.swift`: tab and card reorder maths, `PinboardDrop.ids(from:)`,
  `PinboardReorderDropModifier` (insertion line, only in a pinboard without search). `PinMenuBuilder`:
  "Anheften an ▸". `PinboardDot`: dot on compact cards.
- Hooks in shell files (keep them when changing these files):
  - `PanelModel.perform(_:)`: first statement `if pinboards.intercept(command) { return true }` (sheets take
    Esc/↩/⇧⌘V/text editing and block other panel keys; inline rename takes Esc).
  - `PanelWindowController.textFocus()`: `|| model.pinboards.capturesTextInput` → `.other`.
  - `PanelModel.didHide()`: `pinboards.dismiss()` (closes sheets without saving; an inline tab rename keeps the
    typed name `renameText`, like leaving the field).
  - `PanelView`: `.overlay { PinboardOverlay(controller: model.pinboards) }` after the prompt overlay.
  - `CardView`: `PinboardDot` overlay at the bottom right for compact cards.
- `PinboardTabsView.reservedWidth(searchFieldWidth:)` keeps room for the search field on both sides of the centred
  tabs (at least 630 pt); `PanelToolbar` passes `SearchFieldView.width(for:compact:)`, which grows with the tokens.

### Einstellungen (`Settings/`)
- `SettingsWindowController(context:hotKeys:)` (NSObject, toolbar + window delegate): `show(tab:)`, `showAbout()`
  (own "Über Ablage" window, `AboutView`), `model`. Real `NSWindow` with toolbar tabs (`.preference` style),
  title = tab name, height follows the tab. Confirmations are `NSAlert` sheets (`makeAlert(for:)`), the Paste
  import uses an `NSOpenPanel` sheet that starts in
  Paste's data folder (`PasteStoreLocation`, only checks that folders exist). Live status is refreshed every 2 s
  while the window is open and on app activation; closing or resigning key cancels a running recording.
- Activation: Ablage activates only for Einstellungen and Über Ablage. `ActivationReturn` (`Support/`) remembers
  the last other app that became active; when the last of these two windows closes while Ablage is still active,
  that app is activated again (cooperative: `yieldActivation(to:)` + `activate(from:)`), so typing and the next
  ⇧⌘V go there. Without such an app Ablage hides, unless the panel or an editor is still on screen.
- `SettingsModel` (`@Observable`): bound to `Preferences`; actions `setLaunchAtLogin`, `requestRetention`
  (asks only when older history exists, then purges + blob GC), `eraseHistory`, shortcut recording/reset,
  `importFromPaste` (`PasteImporting.importStore(at:into:dryRun: false)`, default `PasteImporter()`), `loadStats`
  (reloads on `store.revision`), `revealDataFolder`. System dependencies (login item, importer, confirm, file
  chooser, AX check, validator, layout) are replaceable for tests and snapshots.
- `LoginItem.swift`: `LoginItemControlling`, `SystemLoginItem` (`SMAppService.mainApp`, unavailable outside a
  `.app` bundle), `FakeLoginItem`. `prefs.launchAtLogin` is kept in sync with the real status.
- Shortcuts: `ShortcutRecorder` (local `NSEvent` monitor, ⌫ = Keine, Esc = abbrechen; calls
  `HotKeyCenter.suspend()/resume()`), `ShortcutValidator` (rejects: no ⌘/⌃/⌥ except F-keys, reserved system
  keys, other Ablage shortcuts, fixed panel keys via `PanelKeyRouter`, main-menu key equivalents; warns:
  enabled system shortcuts from `CopySymbolicHotKeys`, global ⌘-only or ⌥/⌥⇧-only shortcuts). New
  `PanelCommand` cases need a German name in `ShortcutValidator.name(of:)` (else "Ablage-Befehl").
  Rejections only name things the user can see: hidden main-menu items that never act in the panel (⌘H, ⌘W)
  carry `MenuShortcuts.keyOnlyTag` and are skipped; the hidden menu has no "Im Dock ablegen", because no Ablage
  window can be miniaturized. A click on the recorder field or its x while recording only ends the recording
  (`ShortcutRecorder.consumeClickCancel`), it never removes the shortcut. Key names cover F1–F20, ⌤, ⌧ and
  Hilfe; unknown keys show "Taste <Code>".
- Confirmations (`makeAlert(for:)`): `NSAlert.disableHyphenation()` swaps the informative text's text style font
  (it hyphenates German words such as "blei-ben") for the plain system font of the same size and lays out again.
- `KeyboardLayout.current.displayString(for:)`: key names for the current layout (QWERTZ: the `kVK_ANSI_Y` key
  shows "Z"). `usKeyCode(for:)` maps a key code to the US key code of the letter it types (panel and editor
  key routers). Use it for every user-visible shortcut; `KeyboardShortcut.displayString` uses US names.
  The status menu and `HotKeyCenter.failureMessage` use it too.
- `SoundEffects`: system sounds Pop (copy) and Tink (paste), volume 0.6, only when `prefs.soundEffects`.
- Shared edit: `AblageApp.showAbout()` hides the panel and calls `settings.showAbout()`.

### Bearbeiten (`Edit/`)
- `EditController` (`model.edit`): `edit(item)` (⌘E, context menu), `newTextItem(in:)` (⌘N; a deleted pinboard
  falls back to Verlauf), `beginRename/commitRename/cancelRename` with `renamingItemID` (⌘R, title click).
  One editor at a time: the same item brings its window to the front, another item first closes the open one
  (asking when it has changes). Files beep. In snapshot mode no window is shown, `session` is still set.
- `EditorSession` (kinds `text`, `newText`, `link`, `color`, `image`; documents `TextDocument`, `LinkDocument`,
  `ColorDocument`, `ImageDocument`): `save()` writes through `store.replaceContent` / `store.insert` (new items go
  into the target list without de-duplication), `requestClose(then:)` shows the in-window question
  "Änderungen sichern?" (Verwerfen / Abbrechen / Sichern), `discard()`. "Text erkennen" inserts a new text item
  and selects it in the panel (`didCreateItem`).
- `EditorWindowController` + `EditorPanel`: non-activating floating `NSPanel` centred above the visible
  `AblagePanel`, `sharingType` from the preferences (also when they change). Keys go through the pure
  `EditorKeyRouter` (Esc, ⌘S, ⌘↩, ⌘W, ⌘B/I/U, ⇧⌘E Schreibtools, ⌘A/C/V/X/Z/⇧⌘Z) after
  `KeyboardLayout.usKeyCode(for:)`, so letters follow the current layout (⌘Z on QWERTZ). The main menu's key
  equivalents fire too (⌘Q goes through `applicationShouldTerminate`, see Start and wiring).
- Inline fields that must take the keyboard when they appear (card rename `RenameField`, the name field of
  "Neues Pinboard" / "Pinboard bearbeiten") use `FocusedTextField` (`Support/`): an `NSTextField` that calls
  `makeFirstResponder` itself once it is in a window. `@FocusState` set in `onAppear` left the search field or
  `PanelKeyView` as first responder in the live panel. The typed rename title lives in `EditController.renameText`.
- Hooks in shell files (keep them): `PanelModel+Commands` (`.rename`, `.edit`, `.newItem`,
  Esc cancels a rename, `.type` ends a rename whose field does not have the keyboard),
  `PanelWindowController.textFocus()` (`renamingItemID` → `.other`), `PanelModel.didHide()`
  (`commitPendingRename`: closing the panel keeps the typed title), `CardView` title area (`RenameField`),
  `CardInteraction` title click, `CardMenuBuilder` (Umbenennen, Bearbeiten, Duplizieren).
- Live window tests (`Bearbeiten: Fenster (live)`) run only with `ABLAGE_LIVE_WINDOW_TESTS=1`
  (`ABLAGE_LIVE_CAPTURE_DIR=<dir>` saves captures); they never make the editor key.

### Vorschau (`Preview/`)
- `PreviewController` (`model.preview`): `show(items:selectedIndex:)` (Space via `PanelModel.togglePreview()`,
  context menu "Vorschau"), `close()` (Space, Esc before anything else, panel hide, opening an editor),
  `panelSelectionDidChange()` (every selection change of the panel: clicks, ←/→, typing a search, list switches
  with ⌘←/⌘→ and tabs, store changes; no selection closes the preview). Several selected items show "x von y";
  ←/→ then step the panel cursor through the selected items and keep the selection
  (`PanelModel.move(by:extend:)`). `linkMetadata` is set by `AblageApp` (on-demand fetch for links without
  metadata).
- `PreviewWindowController` + `PreviewPanel`: borderless non-activating `NSPanel` at `.floating + 1`, becomes
  key only when a view in it needs it, `NSGlassEffectView` (radius 24), short fade-in (Reduce Motion respected),
  `sharingType` from `prefs.showDuringScreenSharing` when shown and when it changes. `PreviewLayout` sizes it by content and
  centres it above the visible `AblagePanel` (overlaps the panel from the top when there is no room).
- Keys: the panel stays key, so Space/Esc/←/→ reach `PanelModel`. A local key monitor zooms images
  (⌘+ / ⌘− / ⌘0) and routes keys typed in the preview window back through `PanelKeyRouter` to the panel
  (`PreviewKeys.swift`: `PreviewFocus`, `PreviewKeyAction`). ⌘C/⌘A act on the selection of a focused text view or
  web page (a click into the page makes the preview key: `WKWebView.needsPanelToBecomeKey`). While a field of
  the page has focus (`WKWebView.inputContext != nil`) every key stays on the page except Esc, which closes the
  preview (unless it ends an input method composition). Keys of other Ablage windows (editor, settings) are not
  touched.
- Content (`PreviewKind.of`, `PreviewLoader`): text (`TextPreview`, selectable, RTF/RTFD with grey/black/white
  adapted to light/dark; HTML-only rich text shows as plain text), image (`ImagePreview`, magnification, starts
  fitted), link (`LinkPreview`: `WKWebView` with a non-persistent store only when "Linkvorschauen laden" is on
  and not in snapshots, else a card with title, image and favicon), file (`QLPreviewView`; several files as a
  list; "Datei nicht gefunden"), colour (`ColorPreview`: swatch, HEX/RGB/HSL with Kopieren, which writes plain
  text to `context.pasteService.pasteboard` with the own-write marker of the colour item: the monitor bumps the
  colour, no new item, the preview stays on it), else "Vorschau nicht verfügbar".
- Not yet checked in the running app: the embedded web page of a link (a test-process capture showed an empty
  page area although the page loaded). See §12.

### Snapshot harness
- `SnapshotRegistry.all` = `coreScenes` + one list per area (`Snapshot/Scenes+<Area>.swift`): 73 scenes
  (core 15, search 9, pinboards 12, edit 11, preview 10, settings 14, import 2). A scene has a unique `name`, its
  `owner` area, a size and an async `make` closure returning an `NSView`.
- `SnapshotEnvironment.makeContext(populated:)` builds a fixture store in the scratch dir (`SnapshotFixture`:
  about 28 German items with real app icons, pinboards Arbeit/Uni/Privat, long text, rich text, image, colours,
  links with previews, files), a private defaults suite and a named pasteboard; Accessibility and key posting
  are stubbed off, the clock is fixed. `preload(_:)` warms the image cache, so `.task` loading does not race the
  render. Rendering: offscreen window per appearance, layout passes, `cacheDisplay` at 2x into PNG.
- Liquid Glass cannot render offscreen; snapshots use `FakeGlass` over `SnapshotDesktop`. Check the real glass
  with a live capture (`screencapture -x -l <window id>`, test instance only).
- Core scenes: panel-history, panel-pinboard, panel-empty, panel-compact, panel-compact-small, panel-last,
  panel-scrolled, panel-tall, panel-paused, panel-access-hint, panel-delete-prompt, accessibility-prompt,
  cards-all-kinds, accessibility-prompt-compact, panel-delete-prompt-compact (questions in a low panel).
- Settings scenes render the real settings window (toolbar included) on a backdrop. Offscreen, toggles and
  traffic lights look inactive and every toolbar item gets a box; a live capture shows plain items with only
  the selected one highlighted.

## 11. Code areas and rules for changes

The table records which folder belongs to which area and which shared files an area hooks into. Keep the hooks when changing a shared file.

| Area | Folders | Main types | Hooks in shared files | Snapshot list |
|---|---|---|---|---|
| search (+OCR) | `AblageUI/Search/*`, `AblageCore/Search/*` | `SearchController` (tokens, suggestions, filter browser), `SearchFieldView`, `FilterButton`, `FilterBrowser`, `SearchEngine`, `SearchSuggester`, `OCRService` | `Highlighter` (match rules, file footer), `CardBody` file name snippet, `CardView` footer terms, `CardInteraction` (`search.leaveField()` on click), `CardStripView` empty state for search | `searchScenes` |
| pinboards | `AblageUI/Pinboards/*` | `PinboardController` (sheets, delete question, tab rename, drops), `PinboardTabsView`, `PinboardReorder`, `PinMenuBuilder`, `PinboardDot` | `CardMenuBuilder` pin section, `PanelToolbar` "+" button, `PanelModel.perform` (`intercept`) | `pinboardsScenes` |
| edit | `AblageUI/Edit/*`, `AblageCore/Edit/*` | `EditController`, `EditorSession`, `EditorWindowController`, `EditorKeyRouter`, `RenameField`, `ImageEditing` | `CardView` title area | `editScenes` |
| preview (+link metadata) | `AblageUI/Preview/*`, `AblageCore/Links/*` | `PreviewController`, `PreviewWindowController`, `PreviewLayout`, `PreviewLoader`, `LinkMetadataService` | `CardBody` link body | `previewScenes` |
| settings | `AblageUI/Settings/*` | `SettingsWindowController`, `SettingsModel`, tab views, `ShortcutRecorder`, `ShortcutValidator`, `KeyboardLayout`, `LoginItem`, `SoundEffects` | `StatusItemController` settings entries | `settingsScenes` |
| import | `AblageCore/Import/*` | `PasteImporter`, `PasteStoreReader`, `PastePayloadDecoder`, `PasteImportReport` | `CommandLineRunner.importPaste`; Daten tab calls the importer | `importScenes` |
| shell (core UI) | `App/*`, `Panel/*`, `Cards/*`, `Support/*`, `Snapshot/*`, `main.swift`, `build.sh`, `bundle/`, `icon/` | `AblageApp`, `AppContext`, `PanelWindowController`, `PanelModel`, `PanelKeyRouter`, `CardView`, `SnapshotRunner` | – | `coreScenes` |

Rules for changes:
- UI text German, short, no dashes as punctuation (– —). Ellipsis as in macOS German, with a no-break space:
  `"Einstellungen\u{A0}…"`, `"Import läuft\u{A0}…"`. One word per concept: "Eintrag" (not "Karte"), "HEX",
  "Bedienungshilfen erlauben", "die Ablage" for the bar that opens with ⇧⌘V, "Ablage" alone for the app.
  `UITextRulesTests` scans every string literal in `Sources` for these rules. Use `@ViewState` instead of `@State`
  (see §2).
- Controllers reach the panel through their `weak var panel: PanelModel?` and the shared services through
  `context` (`AppContext`); never create a second `ItemStore`, `Preferences` or monitor.
- The preview, editor and settings windows are separate `NSWindow`/`NSPanel`s of the same app. Clicks in them do
  not hide the panel (only clicks in other apps do). Keys typed in these windows are not routed through
  `PanelKeyRouter` (the preview hands its keys back to the panel, see Vorschau); each window handles its own.
- New panel keys: add a `PanelCommand` case, map it in `PanelKeyRouter`, dispatch it in
  `PanelModel+Commands.swift`, extend `KeyRouterTests`. Coordinate, because these three files are shared.
- Snapshot scenes must be deterministic: use `env.makeContext()`, `env.preload(...)`, the fixed clock, no network.
