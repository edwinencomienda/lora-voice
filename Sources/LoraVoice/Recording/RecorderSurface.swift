import SwiftUI

/// Shared by the waveform and the live caption, including when macOS changes appearance.
struct RecorderSurface: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    static func ink(for scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : Color(red: 0.15, green: 0.14, blue: 0.13)
    }

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        let panel = RoundedRectangle(cornerRadius: 6, style: .continuous)
        content
            .foregroundStyle(Self.ink(for: colorScheme))
            .background {
                panel.fill(dark ? Color(white: 0.04) : Color.white)
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            }
            .overlay {
                panel.strokeBorder(dark ? Color.white.opacity(0.22) : Color.black.opacity(0.10),
                                   lineWidth: dark ? 1 : 0.5)
                    .allowsHitTesting(false)
            }
    }
}
