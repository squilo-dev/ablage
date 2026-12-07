import Foundation

/// A list shown as a tab in the panel: the history or one pinboard.
public enum ItemList: Hashable, Sendable, Codable {
    case history
    case pinboard(PinboardID)

    /// Stable string form for persistence: `"history"` or `"pinboard:<uuid>"`.
    public var storageValue: String {
        switch self {
        case .history: "history"
        case .pinboard(let id): "pinboard:\(id.uuidString)"
        }
    }

    public init?(storageValue: String) {
        if storageValue == "history" {
            self = .history
        } else if storageValue.hasPrefix("pinboard:"),
                  let id = UUID(uuidString: String(storageValue.dropFirst("pinboard:".count))) {
            self = .pinboard(id)
        } else {
            return nil
        }
    }

    public var pinboardID: PinboardID? {
        if case .pinboard(let id) = self { return id }
        return nil
    }
}
