# Import aus Paste

How Paste 7 stores its data, and how Ablage imports it (SPEC §9). Everything below was worked out
from a copy of a backup of a real store (Paste 7.0.0). The store was never opened in
place; nothing here quotes item contents. Code: `Sources/AblageCore/Import/`.

## 1. Files

| File | Content |
|---|---|
| `db.sqlite` (+ `-wal`, `-shm`) | Core Data SQLite store in WAL mode |
| `.db_SUPPORT/_EXTERNAL_DATA/<UUID>` | Core Data "external storage" records (large binary attributes) |

`.db_SUPPORT` is named after the store file (`.<name>_SUPPORT`). The backup had `db.sqlite-shm` but no `-wal`.

Timestamps (`TIMESTAMP` columns) are Core Data dates: seconds since 2001-01-01 UTC
(`Date(timeIntervalSinceReferenceDate:)`, add 978 307 200 for Unix time).

## 2. Tables

Tables the importer reads:

| Table | Columns used | Meaning |
|---|---|---|
| `ZITEMENTITY` | `Z_PK`, `ZIDENTIFIER`, `ZRAWTYPE`, `ZTITLE`, `ZCREATEDAT`, `ZTIMESTAMP`, `ZLIST`, `ZSOURCEAPPLICATION`, `ZDISPLAYORDERINPINBOARD`, `ZDATA`, `ZRAWPREVIEW` | one clipboard item |
| `ZITEMDATAENTITY` | `Z_PK`, `ZRAWPASTEBOARDITEMS` | the pasteboard payload of an item (1:1 via `ZITEMENTITY.ZDATA`) |
| `ZLISTENTITY` | `Z_PK`, `ZIDENTIFIER`, `ZNAME`, `ZRAWTYPE`, `ZRAWATTRIBUTES` | clipboard history list and pinboards |
| `ZLISTMETADATAENTITY` | `ZLIST`, `ZINDEX` | tab order of the lists |
| `ZAPPLICATIONENTITY` | `Z_PK`, `ZBUNDLEIDENTIFIER`, `ZNAME`, `ZRAWICON`, `ZRAWCOLOR` | source apps |

Ignored: `ZDEVICEENTITY` (device name and Paste version per Mac; Ablage has no devices), `ZCHECKSUM`
(Paste's own content hash, 32 hex; not compatible with Ablage's checksum), `ZUPDATEDAT`, `ZLISTENTITY.ZRAWSHARERECORD`
(shared pinboards, NULL here), CloudKit tables (`ZOBJECTMETADATA`, `ZOBJECTPENDINGMAPPING`, `ZOBJECTSHARE`),
Core Data history (`ACHANGE`, `ATRANSACTION`, `ATRANSACTIONSTRING`), `Z_PRIMARYKEY`, `Z_METADATA`, `Z_MODELCACHE`.

### 2.1 Items (`ZITEMENTITY`)

| Column | Meaning |
|---|---|
| `ZIDENTIFIER` | unique id, 32 lowercase hex characters. Becomes Ablage's `importSourceID`. |
| `ZRAWTYPE` | 1 image, 3 file (one or several), 4 link, 5 text. 2 is probably colour (Paste's type list is colour, image, link, multiple files, text, unknown), but the backup has no colour item, so this is not verified. |
| `ZTITLE` | user title, NULL when none (all NULL in the backup) |
| `ZCREATEDAT` | first copy |
| `ZTIMESTAMP` | last copy. **NULL means the item is not in the history** (pinned only), matching Paste's MCP note "timestamp is missing for pinned-only items". |
| `ZLIST` | pinboard (`ZLISTENTITY.Z_PK`) or NULL. History membership is not stored here: no item points at the clipboard list. |
| `ZDISPLAYORDERINPINBOARD` | position inside the pinboard, 0-based, gaps possible; 0 for unpinned items |
| `ZSOURCEAPPLICATION` | `ZAPPLICATIONENTITY.Z_PK` |

So an item can be in the history and in one pinboard at the same time, exactly like Ablage's model.
In the backup all history items have `ZTIMESTAMP` within 30 days before the backup, while the pinned ones go back
four months: retention ("Keep History") does not touch pinned items.

### 2.2 Payload (`ZITEMDATAENTITY.ZRAWPASTEBOARDITEMS`)

A Core Data binary attribute with "Allows External Storage":

- first byte `0x01`: the value follows inline;
- first byte `0x02`: the value is in `_EXTERNAL_DATA/<UUID>`; the UUID follows as ASCII, NUL-terminated
  (38 bytes in total).

The value is a binary plist, either plain (`bplist00…`) or inside Apple's compression container
(`bvxn` LZVN blocks for small values, `bvx2` LZFSE, `bvx-` uncompressed, ending with `bvx$`;
`NSData.decompressed(using: .lzfse)` reads all of them). In the backup: 145 inline, 117 inline compressed,
76 external, 5 external compressed.

The plist is what Swift's `PropertyListEncoder` writes for `[PasteboardItem]`:

```
[ { "types": [String],                 // every type of the pasteboard item, in the original order
    "dataByType": { String: Data } } ] // one entry per type
```

One dictionary per pasteboard item (file copies with several files have several). Every type in `types` had
data in the backup; some data is empty (e.g. empty `public.utf8-plain-text` next to PowerPoint shapes, Microsoft
OLE source types). Paste keeps everything, including app-private types (`com.microsoft.*`, `org.chromium.*`,
`dyn.*`, `com.apple.WebKit.custom-pasteboard-data`, webarchives of up to 19 MB).

`com.wiheads.paste` (empty data) marks pasteboards that Paste wrote itself; it appears together with
`org.nspasteboard.source`.

File items: `public.file-url` mostly holds **file reference URLs** (`file:///.file/id=<volume>.<inode>`).
They resolve only while the file exists on the same volume; otherwise Foundation turns them into the scheme
`com-apple-unresolvable-file-reference-url`. 4 of 33 file items in the backup no longer resolve.

### 2.3 Preview (`ZITEMENTITY.ZRAWPREVIEW`)

A binary plist (Swift `Codable`), not wrapped. Key `type`: `"text"`, `"image"`, `"files"`, `"link"`.

| type | Keys |
|---|---|
| text | `text` (a string, or attributed runs: an array alternating string and attribute dictionary, or `{attributeTable, runs}`), `textLength` |
| image | `imageData` (JPEG or PNG thumbnail), `imageSize` (`[width, height]` in points) |
| files | `filePaths` (absolute paths at copy time), `filesImageData`, `filesTotalSize` |
| link | `url` (`{"relative": String}`, Swift's `URL` encoding), `urlName` (page title), `urlIconData`, `urlImageData` |

Paste has no OCR column; text recognition results are not stored.

### 2.4 Lists (`ZLISTENTITY`, `ZLISTMETADATAENTITY`)

| `ZRAWTYPE` | `ZRAWATTRIBUTES` (JSON) | Meaning |
|---|---|---|
| 1 | `{"type":"clipboard","capacity":30}` | the clipboard history, identifier `sharedPasteboardHistory`; `capacity` is "Keep History" in days (inferred from the item dates) |
| 2 | `{"colorCode":15750477,"type":"pinboard"}` | a pinboard; `colorCode` is 0xRRGGBB (here `#F0554D`, Paste's red) |

Paste has eight pinboard colours: red `#F0554D`, orange `#FA9214`, yellow `#FAB700`, green `#52CC64`, blue `#62A9F5`,
purple `#B663E0`, pink `#FA506F`, gray `#8F8F93`. They map to Ablage's colours of the same name
(`PasteStoreFormat.pinboardColor`); by distance alone pink would become red and blue teal. Other codes get the nearest
colour.

`ZLISTMETADATAENTITY.ZINDEX` is the tab position (clipboard 0, pinboards from 1).

### 2.5 Apps (`ZAPPLICATIONENTITY`)

`ZBUNDLEIDENTIFIER` (unique), `ZNAME` (localized name; can contain invisible format characters such as a soft hyphen
in "System­informationen" or a left-to-right mark before "WhatsApp"), `ZRAWICON` (PNG, 256 × 256 px) and
`ZRAWCOLOR`, the card header colour as 0xAARRGGBB. `0xFF7F7F7F` is Paste's grey for apps without own colour.

### 2.6 The backup in numbers

343 items: 226 text, 67 image, 33 file, 17 link, 0 colour. 335 history only, 7 history and pinboard, 1 pinboard
only. Lists: "Zwischenablage" (history) and one pinboard "Nützliche Links" with 8 items. 59 apps, 20 of them used by
items. 2 devices. 81 external files. About 80 MB on disk.

## 3. Mapping to Ablage

| Paste | Ablage |
|---|---|
| `ZIDENTIFIER` | `ClipItem.importSourceID` (idempotent re-runs) |
| all pasteboard items and types, in order | representations; only `com.wiheads.paste` is dropped |
| `ZTITLE` | `title` |
| `ZCREATEDAT` | `createdAt` |
| `ZTIMESTAMP` (else `ZCREATEDAT`) | `lastCopiedAt` |
| `ZTIMESTAMP != NULL` or no pinboard | `inHistory` |
| `ZLIST` (pinboard) | `pinboardID`; order from `ZDISPLAYORDERINPINBOARD` ascending = left to right |
| source app | `SourceApp` (bundle id, cleaned name); `apps` row with Paste's icon scaled to 128 px and header colour (grey → neutral) when Ablage does not know the app yet |
| link preview | `urlName` → link title; `urlIconData` / `urlImageData` → link icon and image, marked as fetched (no network request) |
| pinboard | name, closest `PinboardColor`, tab order, `importSourceID` = list identifier; an Ablage pinboard with the same name and no import id is reused |

Kinds: Ablage's classifier decides, so imported items behave like captured ones. Three exceptions keep what
Paste showed: Paste images with image data stay images (PowerPoint shapes also carry text, which Ablage would
call text), Paste links with a parsed URL stay links, Paste files whose file references no longer resolve become
files with the paths from the preview. Remaining differences are counted in the report ("Anderer Typ als in Paste").
In the backup there are none.

De-duplication follows Ablage (SPEC §3): content with the same checksum as an existing item is merged into it
(`lastCopiedAt` = later of both, pinned if the Paste item was). The merged item keeps the first Paste id; a re-run
counts the others as "Schon importiert".

Not imported: devices, Paste's checksums, previews (except link metadata and file paths), the history
capacity (Ablage keeps its own "Verlauf behalten"), CloudKit and sharing data. Retention runs after the import as
usual, so history items older than Ablage's setting leave the history right away (pinned ones stay pinned).

Safety: the importer copies `db.sqlite` (+ `-wal`, `-shm`) into a private temp folder, opens only the copy
read-only (immutable without WAL), reads `_EXTERNAL_DATA` files in place and deletes the copy afterwards.
External file names must look like UUIDs (no path traversal). The report has counts and pinboard names only.

## 4. Use and verification

```sh
# never the original store, never the backup itself: copy first
cp -R <backup of a Paste store>/ <scratch>/paste-copy/
ABLAGE_DATA_DIR=<scratch>/data .build/debug/Ablage --import-paste <scratch>/paste-copy/db.sqlite --dry-run
ABLAGE_DATA_DIR=<scratch>/data .build/debug/Ablage --import-paste <scratch>/paste-copy/db.sqlite
# opt-in round trip test (counts only in the output):
ABLAGE_PASTE_STORE_COPY=<scratch>/paste-copy/db.sqlite swift test --filter PasteImportStoreCopyTests
```

`--import-paste` takes the `db.sqlite` file or its folder. In code:
`PasteImporter(onProgress:).importStore(at:into:dryRun:)` returns a `PasteImportReport`; `summaryLines` is the
German summary.

Result on a copy of the backup (6 Dec 2026, debug build, about 1.3 s):

- Dry run and real run report the same: 342 new items (226 text, 17 link, 67 image, 32 file), 1 merged
  (two Paste file items pointing to the same paths), 0 skipped, 0 errors, 1 pinboard (red), 20 apps.
- Per kind and per list the result equals Paste: 342 in the history (341 Ablage items, one of them the merge),
  8 in "Nützliche Links" in Paste's order, 1 of them pinned only.
- Checked independently (Python decoder against the Ablage database): kind, `createdAt`, `lastCopiedAt` (the
  merge target has the later time of both), app, history and pinboard membership and title match for all 342
  items; representations are stored in Paste's order for all 342.
- Every item copied to a named pasteboard returns identical bytes for every type; the only extra type is
  Ablage's own marker. (The pasteboard server reorders some types when reading back; the bytes are unchanged.)
- Second run: 0 new, 343 already imported, no new rows.
- The Ablage data folder grows to about 123 MB: Ablage stores blobs uncompressed.
