import AblageCore
import AppKit
import SwiftUI

/// "Farbe bearbeiten": saturation/brightness field, hue bar, before/after swatch, hex field, colour sampler.
struct ColorEditorView: View {
    @Bindable var document: ColorDocument
    var session: EditorSession
    @FocusState private var hexFocused: Bool

    var body: some View {
        VStack(spacing: 14) {
            SaturationBrightnessPad(document: document)
                .frame(height: 170)
            HueBar(document: document)
                .frame(height: 18)
            HStack(spacing: 12) {
                ColorComparison(original: RGB(hex: document.originalHex), current: document.rgb)
                    .frame(width: 72, height: 30)
                Text("HEX")
                    .foregroundStyle(.secondary)
                TextField("#RRGGBB", text: $document.hexText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13).monospaced())
                    .frame(width: 104)
                    .focused($hexFocused)
                    .onSubmit {
                        document.commitHexText()
                        session.saveAndClose()
                    }
                    .onChange(of: hexFocused) { _, focused in
                        if !focused { document.commitHexText() }
                    }
                if !document.isValid {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                        .help("HEX-Wert wie #FF6B35")
                }
                Spacer(minLength: 0)
                Button {
                    sampleColor()
                } label: {
                    Image(systemName: "eyedropper")
                        .frame(width: 18)
                }
                .help("Farbe vom Bildschirm aufnehmen")
                .accessibilityLabel("Pipette")
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func sampleColor() {
        guard !session.context.isSnapshot else { return }
        let document = document
        NSColorSampler().show { color in
            guard let color, let srgb = color.usingColorSpace(.sRGB) else { return }
            let rgb = RGB(red: Double(srgb.redComponent), green: Double(srgb.greenComponent), blue: Double(srgb.blueComponent))
            Task { @MainActor in document.setRGB(rgb) }
        }
    }
}

/// Saturation left to right, brightness bottom to top, for the current hue.
struct SaturationBrightnessPad: View {
    var document: ColorDocument

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let hsb = document.hsb
            let pure = HSB(hue: hsb.hue, saturation: 1, brightness: 1).rgb.color
            ZStack {
                Rectangle().fill(pure)
                LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
            }
            .clipShape(.rect(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
            )
            .overlay(alignment: .topLeading) {
                Circle()
                    .strokeBorder(.white, lineWidth: 2.5)
                    .background(Circle().fill(document.rgb.color))
                    .shadow(color: .black.opacity(0.35), radius: 2)
                    .frame(width: 18, height: 18)
                    .offset(x: hsb.saturation * size.width - 9, y: (1 - hsb.brightness) * size.height - 9)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                var next = document.hsb
                next.saturation = min(max(value.location.x / max(size.width, 1), 0), 1)
                next.brightness = 1 - min(max(value.location.y / max(size.height, 1), 0), 1)
                document.setHSB(next)
            })
            .accessibilityElement()
            .accessibilityLabel("Sättigung und Helligkeit")
        }
    }
}

/// Hue from red over the spectrum back to red.
struct HueBar: View {
    var document: ColorDocument

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let stops = stride(from: 0.0, through: 1.0, by: 1.0 / 6).map {
                HSB(hue: $0 == 1 ? 0.9999 : $0, saturation: 1, brightness: 1).rgb.color
            }
            Capsule()
                .fill(LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                .overlay(alignment: .leading) {
                    Circle()
                        .strokeBorder(.white, lineWidth: 2.5)
                        .background(Circle().fill(HSB(hue: document.hsb.hue, saturation: 1, brightness: 1).rgb.color))
                        .shadow(color: .black.opacity(0.35), radius: 2)
                        .frame(width: height + 4, height: height + 4)
                        .offset(x: document.hsb.hue * (width - height) - 2)
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    var next = document.hsb
                    next.hue = min(max((value.location.x - height / 2) / max(width - height, 1), 0), 0.9999)
                    document.setHSB(next)
                })
                .accessibilityElement()
                .accessibilityLabel("Farbton")
        }
    }
}

/// Left half the stored colour, right half the edited one.
struct ColorComparison: View {
    var original: RGB?
    var current: RGB

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill((original ?? current).color)
            Rectangle().fill(current.color)
        }
        .clipShape(.rect(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
        )
        .help("Links vorher, rechts nachher")
    }
}
