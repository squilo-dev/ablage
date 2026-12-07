import AblageCore
import SwiftUI

/// Content of the settings window: the selected tab. The tabs themselves are toolbar items of the window
/// (`SettingsWindowController`), as in other macOS settings windows.
struct SettingsView: View {
    var model: SettingsModel

    static let width: CGFloat = 580

    var body: some View {
        content
            .formStyle(.grouped)
            .frame(width: Self.width)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var content: some View {
        switch model.tab {
        case .general: GeneralSettingsView(model: model)
        case .shortcuts: ShortcutSettingsView(model: model)
        case .privacy: PrivacySettingsView(model: model)
        case .data: DataSettingsView(model: model)
        }
    }
}

/// A status line with a coloured symbol, used for permissions and login item state.
struct StatusLine: View {
    enum Tone {
        case ok, warning, error, info

        var symbol: String {
            switch self {
            case .ok: "checkmark.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .error: "xmark.octagon.fill"
            case .info: "info.circle"
            }
        }

        var color: Color {
            switch self {
            case .ok: .green
            case .warning: .orange
            case .error: .red
            case .info: .secondary
            }
        }
    }

    var tone: Tone
    var text: String

    var body: some View {
        Label {
            Text(text)
                .foregroundStyle(tone == .error ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: tone.symbol)
                .foregroundStyle(tone.color)
        }
        .font(.callout)
    }
}

extension ShortcutNotice {
    var tone: StatusLine.Tone {
        switch self {
        case .error: .error
        case .warning: .warning
        case .info: .info
        }
    }

    var text: String {
        switch self {
        case .error(let text), .warning(let text), .info(let text): text
        }
    }
}
