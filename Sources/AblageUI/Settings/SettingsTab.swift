/// Tabs of the settings window (SPEC §8).
public enum SettingsTab: String, CaseIterable, Sendable {
    case general
    case shortcuts
    case privacy
    case data

    public var title: String {
        switch self {
        case .general: "Allgemein"
        case .shortcuts: "Tastenkürzel"
        case .privacy: "Datenschutz"
        case .data: "Daten"
        }
    }

    public var symbol: String {
        switch self {
        case .general: "gearshape"
        case .shortcuts: "keyboard"
        case .privacy: "hand.raised"
        case .data: "externaldrive"
        }
    }

    /// From `ablage://settings?tab=…` (German or English names).
    public init?(urlValue: String) {
        switch urlValue.lowercased() {
        case "general", "allgemein": self = .general
        case "shortcuts", "tastenkürzel", "tastenkuerzel": self = .shortcuts
        case "privacy", "datenschutz": self = .privacy
        case "data", "daten": self = .data
        default: return nil
        }
    }
}
