import AblageCore
import Foundation

/// Commands of the `ablage://` URL scheme (SPEC §2).
public enum URLCommand: Equatable, Sendable {
    /// `ablage://show`, `ablage://show?list=history`, `ablage://show?list=<Pinboard-Name>`.
    case show(ListSelector?)
    /// `ablage://hide`
    case hide
    /// `ablage://search?q=<text>`
    case search(String)
    /// `ablage://settings`, optional `?tab=allgemein|tastenkürzel|datenschutz|daten`.
    case settings(SettingsTab?)

    public enum ListSelector: Equatable, Sendable {
        case history
        case pinboard(name: String)
    }

    public static let scheme = "ablage"

    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        // ablage://show → host "show"; ablage:show → path "show".
        let name = (url.host() ?? components?.path ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let query = Dictionary(
            (components?.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
        switch name {
        case "show", "open":
            if let list = query["list"], !list.isEmpty {
                let lowered = list.lowercased()
                self = .show(lowered == "history" || lowered == "verlauf" ? .history : .pinboard(name: list))
            } else {
                self = .show(nil)
            }
        case "hide":
            self = .hide
        case "search":
            self = .search(query["q"] ?? "")
        case "settings", "einstellungen":
            self = .settings(query["tab"].flatMap(SettingsTab.init(urlValue:)))
        default:
            return nil
        }
    }
}

extension URLCommand.ListSelector {
    /// The list for this selector, matching pinboard names case-insensitively.
    @MainActor
    public func resolve(in store: ItemStore) -> ItemList? {
        switch self {
        case .history:
            return .history
        case .pinboard(let name):
            let wanted = name.trimmingCharacters(in: .whitespaces)
            return store.pinboards
                .first { $0.name.compare(wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
                .map { .pinboard($0.id) }
        }
    }
}
