import AppKit
import ServiceManagement

/// State of "Beim Anmelden öffnen".
public enum LoginItemStatus: Equatable, Sendable {
    case enabled
    case disabled
    /// Registered, but blocked in Systemeinstellungen > Allgemein > Anmeldeobjekte & Erweiterungen.
    case requiresApproval
    /// Not possible in this process (no app bundle, e.g. `swift run` or snapshots).
    case unavailable

    /// The toggle shows "on" for these states.
    public var isRegistered: Bool { self == .enabled || self == .requiresApproval }
}

/// Registers Ablage as login item. Replaceable in tests and snapshots.
@MainActor
public protocol LoginItemControlling: AnyObject {
    var status: LoginItemStatus { get }
    func setEnabled(_ enabled: Bool) throws
    func openSystemSettings()
}

/// `SMAppService.mainApp`. Works only for the bundled app (`build/Ablage.app`, `~/Applications/Ablage.app`).
@MainActor
public final class SystemLoginItem: LoginItemControlling {
    public init() {}

    private var isBundledApp: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    public var status: LoginItemStatus {
        guard isBundledApp else { return .unavailable }
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered, .notFound: return .disabled
        @unknown default: return .disabled
        }
    }

    public func setEnabled(_ enabled: Bool) throws {
        guard isBundledApp else { throw LoginItemError.unavailable }
        let service = SMAppService.mainApp
        if enabled {
            guard service.status != .enabled else { return }
            try service.register()
        } else {
            guard service.status == .enabled || service.status == .requiresApproval else { return }
            try service.unregister()
        }
    }

    public func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

public enum LoginItemError: Error, CustomStringConvertible {
    case unavailable

    public var description: String { "Nur in der installierten App möglich." }
}

/// In-memory login item for snapshots and tests.
@MainActor
public final class FakeLoginItem: LoginItemControlling {
    public var status: LoginItemStatus
    /// Thrown by the next `setEnabled`.
    public var error: Error?
    /// Status after enabling (e.g. `.requiresApproval`).
    public var statusAfterEnabling: LoginItemStatus = .enabled
    public private(set) var settingsOpened = 0

    public init(status: LoginItemStatus = .disabled) {
        self.status = status
    }

    public func setEnabled(_ enabled: Bool) throws {
        if let error {
            self.error = nil
            throw error
        }
        status = enabled ? statusAfterEnabling : .disabled
    }

    public func openSystemSettings() {
        settingsOpened += 1
    }
}
