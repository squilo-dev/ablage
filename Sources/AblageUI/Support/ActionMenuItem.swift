import AppKit

/// An `NSMenuItem` that runs a closure. Used for context menus and the status item menu.
@MainActor
public final class ActionMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    public init(_ title: String, symbol: String? = nil, keyEquivalent: String = "",
                modifiers: NSEvent.ModifierFlags = [.command], handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
        keyEquivalentModifierMask = modifiers
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func run() { handler() }
}

extension NSMenu {
    /// A menu item that only opens a submenu.
    static func submenuItem(_ title: String, symbol: String? = nil, menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        item.submenu = menu
        return item
    }

    /// A disabled informational line.
    static func infoItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
