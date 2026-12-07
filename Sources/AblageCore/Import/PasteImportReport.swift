import Foundation

/// Result of a Paste import (SPEC §9). Contains counts and list names only, never item contents.
public struct PasteImportReport: Hashable, Sendable {
    /// Number of items of one Paste pinboard.
    public struct PinboardCount: Hashable, Sendable {
        public var name: String
        public var count: Int

        public init(name: String, count: Int) {
            self.name = name
            self.count = count
        }
    }

    public var dryRun: Bool
    /// Newly imported items per kind.
    public var importedByKind: [ItemKind: Int]
    /// Items whose `importSourceID` already existed (earlier import).
    public var alreadyImported: Int
    /// Imported items that matched existing content and were merged (de-duplicated).
    public var merged: Int
    public var pinboardsCreated: Int
    public var pinboardsExisting: Int
    /// Items not imported, with a short reason each ("leerer Inhalt", "unbekanntes Format", …).
    public var skipped: [String: Int]
    /// Errors that did not stop the import.
    public var errors: [String]

    /// Items in the Paste store.
    public var sourceItems: Int
    /// Paste items per kind, by Paste's own type.
    public var sourceByKind: [ItemKind: Int]
    /// Paste items in the clipboard history (pinned items can be in both).
    public var sourceInHistory: Int
    /// Paste pinboards in tab order with their item counts.
    public var sourcePinboards: [PinboardCount]
    /// Items whose Ablage kind differs from Paste's type, e.g. "Text → Link": 2.
    public var kindChanges: [String: Int]
    /// Source apps added with name, icon and header colour from Paste.
    public var appsAdded: Int

    public init(
        dryRun: Bool,
        importedByKind: [ItemKind: Int] = [:],
        alreadyImported: Int = 0,
        merged: Int = 0,
        pinboardsCreated: Int = 0,
        pinboardsExisting: Int = 0,
        skipped: [String: Int] = [:],
        errors: [String] = [],
        sourceItems: Int = 0,
        sourceByKind: [ItemKind: Int] = [:],
        sourceInHistory: Int = 0,
        sourcePinboards: [PinboardCount] = [],
        kindChanges: [String: Int] = [:],
        appsAdded: Int = 0
    ) {
        self.dryRun = dryRun
        self.importedByKind = importedByKind
        self.alreadyImported = alreadyImported
        self.merged = merged
        self.pinboardsCreated = pinboardsCreated
        self.pinboardsExisting = pinboardsExisting
        self.skipped = skipped
        self.errors = errors
        self.sourceItems = sourceItems
        self.sourceByKind = sourceByKind
        self.sourceInHistory = sourceInHistory
        self.sourcePinboards = sourcePinboards
        self.kindChanges = kindChanges
        self.appsAdded = appsAdded
    }

    public var importedCount: Int { importedByKind.values.reduce(0, +) }
    public var skippedCount: Int { skipped.values.reduce(0, +) }
}

public enum PasteImportError: Error, Equatable, Sendable, CustomStringConvertible {
    case notImplemented
    case storeNotFound(String)
    case unsupportedFormat(String)

    public var description: String {
        switch self {
        case .notImplemented: "Import aus Paste ist noch nicht verfügbar."
        case .storeNotFound(let path): "Keine Paste-Datenbank gefunden: \(path)"
        case .unsupportedFormat(let detail): "Format nicht unterstützt: \(detail)"
        }
    }
}
