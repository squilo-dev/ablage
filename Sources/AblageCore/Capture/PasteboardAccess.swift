import AppKit

/// Whether Ablage may read the pasteboard without asking (macOS 15.4+ pasteboard privacy, SPEC §2).
///
/// Mapped from `NSPasteboard.accessBehavior`. Named pasteboards (`ABLAGE_PASTEBOARD`) always allow access.
public enum PasteboardAccessState: String, Sendable, Hashable {
    /// "Immer erlauben" in System Settings, or a named pasteboard. Capture works.
    case allowed
    /// Never asked yet. The first read shows the system alert and lists Ablage in System Settings.
    case notDetermined
    /// System Settings is set to "Fragen": every programmatic read would show an alert.
    /// The monitor does not capture in this state.
    case ask
    /// "Nie erlauben". Nothing can be captured.
    case denied

    /// True when the monitor captures automatically in this state.
    public var allowsAutomaticCapture: Bool {
        self == .allowed || self == .notDetermined
    }

    /// True when the UI should show the hint how to allow access.
    public var needsUserAction: Bool {
        self == .ask || self == .denied
    }
}

public enum PasteboardAccess {
    public static func state(of pasteboard: NSPasteboard) -> PasteboardAccessState {
        switch pasteboard.accessBehavior {
        case .alwaysAllow: .allowed
        case .default: .notDetermined
        case .ask: .ask
        case .alwaysDeny: .denied
        @unknown default: .ask
        }
    }

    /// System Settings → Datenschutz & Sicherheit → Aus anderen Apps einsetzen (anchor `Privacy_Pasteboard`).
    public static let privacySettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")!
}
