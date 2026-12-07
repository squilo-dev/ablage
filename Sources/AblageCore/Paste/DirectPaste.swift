import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Direct paste: Accessibility trust and the synthetic ⌘V.
public enum DirectPaste {
    /// True when Ablage may post keyboard events (Accessibility granted).
    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Checks trust and, with `prompt`, shows the system dialog that leads to System Settings.
    @discardableResult
    public static func requestTrust(prompt: Bool = true) -> Bool {
        // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt (a mutable C global).
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// System Settings → Datenschutz & Sicherheit → Bedienungshilfen.
    public static let accessibilitySettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    /// Command flag including the left-command device bit, without any other modifier.
    static let commandFlags = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x0000_0008)

    /// Key-down and key-up events for ⌘V with clean modifier flags (modifiers the user still holds,
    /// e.g. ⇧ from ⇧↩, are not included). Creating events has no side effects.
    public static func makeCommandVEvents() -> (down: CGEvent, up: CGEvent)? {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        let keyCode = CGKeyCode(kVK_ANSI_V)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return nil }
        down.flags = commandFlags
        up.flags = commandFlags
        return (down, up)
    }

    /// Posts ⌘V to the frontmost app. Returns false without Accessibility trust.
    @discardableResult
    public static func postCommandV() -> Bool {
        guard isTrusted, let events = makeCommandVEvents() else { return false }
        events.down.post(tap: .cgSessionEventTap)
        events.up.post(tap: .cgSessionEventTap)
        return true
    }
}
