import AppKit

/// Debug and test switches read from the process environment (SPEC §2).
///
/// - `ABLAGE_DATA_DIR=<dir>`: data location instead of `~/Library/Application Support/Ablage/`.
/// - `ABLAGE_PASTEBOARD=<name>`: monitor and write `NSPasteboard(name:)` instead of `.general`.
/// - `ABLAGE_DISABLE_HOTKEY=1`: do not register global hot keys.
/// - `ABLAGE_DOCK_ICON=1`: run as a regular app with a Dock icon, so screen tools that only drive approved apps
///   can be given Ablage for a live test. Same bundle and signature, so privacy grants stay.
public struct AblageEnvironment: Sendable, Hashable {
    public var dataDirectory: URL?
    public var pasteboardName: String?
    public var hotKeysDisabled: Bool
    public var showsDockIcon: Bool

    public init(
        dataDirectory: URL? = nil, pasteboardName: String? = nil, hotKeysDisabled: Bool = false,
        showsDockIcon: Bool = false
    ) {
        self.dataDirectory = dataDirectory
        self.pasteboardName = pasteboardName
        self.hotKeysDisabled = hotKeysDisabled
        self.showsDockIcon = showsDockIcon
    }

    public init(variables: [String: String]) {
        if let dir = variables["ABLAGE_DATA_DIR"], !dir.isEmpty {
            dataDirectory = URL(fileURLWithPath: (dir as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            dataDirectory = nil
        }
        if let name = variables["ABLAGE_PASTEBOARD"], !name.isEmpty {
            pasteboardName = name
        } else {
            pasteboardName = nil
        }
        let hotKey = variables["ABLAGE_DISABLE_HOTKEY"]?.lowercased() ?? ""
        hotKeysDisabled = ["1", "true", "yes"].contains(hotKey)
        let dockIcon = variables["ABLAGE_DOCK_ICON"]?.lowercased() ?? ""
        showsDockIcon = ["1", "true", "yes"].contains(dockIcon)
    }

    /// `.accessory` (menu bar app), or `.regular` with `ABLAGE_DOCK_ICON=1`.
    public var activationPolicy: NSApplication.ActivationPolicy {
        showsDockIcon ? .regular : .accessory
    }

    /// The environment of the running process.
    public static var current: AblageEnvironment {
        AblageEnvironment(variables: ProcessInfo.processInfo.environment)
    }

    /// True when Ablage works on a named pasteboard instead of the general one.
    public var usesNamedPasteboard: Bool { pasteboardName != nil }

    /// The pasteboard Ablage monitors and writes to.
    public func pasteboard() -> NSPasteboard {
        if let pasteboardName { return NSPasteboard(name: NSPasteboard.Name(pasteboardName)) }
        return .general
    }
}
