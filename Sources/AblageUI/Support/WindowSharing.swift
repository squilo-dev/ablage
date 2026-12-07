import AblageCore
import AppKit

extension Preferences {
    /// "Bei Bildschirmfreigabe anzeigen": visible to screen sharing and recordings when on, hidden otherwise.
    /// Applies to every Ablage window that shows clipboard content (panel, editor, preview).
    var windowSharingType: NSWindow.SharingType { showDuringScreenSharing ? .readOnly : .none }
}
