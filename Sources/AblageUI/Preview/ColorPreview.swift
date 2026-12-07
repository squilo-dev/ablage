import AblageCore
import SwiftUI

/// Colour: a large swatch and HEX, RGB and HSL with copy buttons.
struct ColorPreview: View {
    var color: RGB
    var copy: (String) -> Void
    @ViewState private var copied: ColorFormat?
    @ViewState private var resetTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(color.color)
                .overlay {
                    Text(color.hex)
                        .font(.system(size: 30, weight: .semibold, design: .monospaced))
                        .foregroundStyle(color.prefersDarkText ? Color.black.opacity(0.8) : Color.white)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                }
                .frame(maxHeight: .infinity)
            VStack(spacing: 0) {
                ForEach(Array(ColorFormat.allCases.enumerated()), id: \.element) { index, format in
                    if index > 0 {
                        Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1).padding(.leading, 14)
                    }
                    row(format)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(PreviewColors.surface)
            )
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
    }

    private func row(_ format: ColorFormat) -> some View {
        let value = format.string(for: color)
        let isCopied = copied == format
        return HStack(spacing: 12) {
            Text(format.rawValue)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .leading)
            Text(value)
                .font(.system(size: 14, design: .monospaced))
                .textSelection(.enabled)
            Spacer(minLength: 8)
            Button {
                copy(value)
                copied = format
                resetTask?.cancel()
                resetTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    guard !Task.isCancelled else { return }
                    copied = nil
                }
            } label: {
                Label(isCopied ? "Kopiert" : "Kopieren", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isCopied ? Color.green : Color.primary)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("\(format.rawValue) kopieren")
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }
}

/// "Vorschau nicht verfügbar."
struct UnavailablePreview: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "eye.slash")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(.secondary)
            Text("Vorschau nicht verfügbar")
                .font(.system(size: 17, weight: .semibold))
            Text("Der Inhalt ist gespeichert und kann eingefügt werden.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
