import AblageCore
import AppKit
import SwiftUI

/// "Über Ablage": icon, name, version and a short line, in its own small window.
struct AboutView: View {
    var icon: NSImage
    var version: String

    static let size = CGSize(width: 300, height: 260)

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 96, height: 96)
                .padding(.bottom, 6)
            Text("Ablage")
                .font(.title2.weight(.semibold))
            Text(version)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text("Zwischenablage-Verlauf für macOS.")
                .font(.callout)
                .padding(.top, 8)
            Text("Freie Software unter der MIT-Lizenz.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(width: Self.size.width, height: Self.size.height)
    }

    /// "Version 1.0 (1)", or "Entwicklungsversion" outside the app bundle.
    static func versionText(bundle: Bundle = .main) -> String {
        let info = bundle.infoDictionary ?? [:]
        guard let short = info["CFBundleShortVersionString"] as? String else { return "Entwicklungsversion" }
        if let build = info["CFBundleVersion"] as? String, build != short { return "Version \(short) (\(build))" }
        return "Version \(short)"
    }

    static var appIcon: NSImage {
        NSImage(named: NSImage.applicationIconName) ?? NSApp.applicationIconImage ?? NSImage()
    }
}
