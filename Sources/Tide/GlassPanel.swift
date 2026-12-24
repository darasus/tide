import SwiftUI

struct TideAppearance {
    static let disableGlass = ProcessInfo.processInfo.environment["TIDE_NO_GLASS"] != nil

    let scheme: ColorScheme
    private var dark: Bool { scheme == .dark }

    var download: Color {
        dark ? Color(red: 0.46, green: 0.81, blue: 1) : Color(red: 0, green: 0.28, blue: 0.62)
    }
    var upload: Color {
        dark ? Color(red: 0.39, green: 0.94, blue: 0.78) : Color(red: 0, green: 0.34, blue: 0.24)
    }
    var error: Color {
        dark ? Color(red: 1, green: 0.66, blue: 0.63) : Color(red: 0.65, green: 0.09, blue: 0.09)
    }
}

private struct GlassPanel: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    let radius: CGFloat
    let tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let base: Color = scheme == .dark ? .black : .white
        // Keep text and controls outside the glass vibrancy layer. A subtle backing
        // stabilizes contrast where a row scrolls over the brightest waves.
        content.background {
            if reduceTransparency || TideAppearance.disableGlass {
                shape.fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(shape.strokeBorder(.primary.opacity(0.18)))
            } else if #available(macOS 26, *) {
                shape.fill(base.opacity(contrast == .increased ? 0.50 : 0.20))
                    .glassEffect(.regular, in: shape)
            } else {
                shape.fill(.regularMaterial)
                    .overlay(shape.strokeBorder(.primary.opacity(0.12)))
            }
            if let tint { shape.fill(tint.opacity(0.15)) }
        }
    }
}

extension View {
    func panel(radius: CGFloat = 17, tint: Color? = nil) -> some View {
        modifier(GlassPanel(radius: radius, tint: tint))
    }
}
