import SwiftUI

struct TorrentDropTarget: ViewModifier {
    let add: ([Source]) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var targeted = false
    @State private var splash: Splash?

    private struct Splash {
        let center: CGPoint
        let start = Date()
    }

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .overlay {
                ZStack {
                    if targeted {
                        DropPrompt()
                            .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.96)))
                    }
                    if let splash, !reduceMotion {
                        DropRipple(center: splash.center, start: splash.start)
                            .task(id: splash.start) {
                                try? await Task.sleep(for: .milliseconds(700))
                                if !Task.isCancelled { self.splash = nil }
                            }
                    }
                }
                .clipped()
                .allowsHitTesting(false)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: targeted)
            }
            .dropDestination(for: URL.self) { urls, location in
                let sources = urls.compactMap { Source($0.absoluteString) }
                targeted = false
                if !sources.isEmpty && !reduceMotion { splash = Splash(center: location) }
                add(sources)
                return !sources.isEmpty
            } isTargeted: { hovering in
                if hovering { splash = nil }
                targeted = hovering
            }
    }
}

private struct DropPrompt: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 365
            let dark = scheme == .dark
            let blue = TideAppearance(scheme: scheme).download
            let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { tick in
                let time = reduceMotion ? 0 : tick.date.timeIntervalSinceReferenceDate
                let border = AngularGradient(
                    colors: [blue, .blue, .cyan, blue, .indigo, .cyan, blue],
                    center: .center, angle: .radians(time.truncatingRemainder(dividingBy: 8) * .pi / 4))
                ZStack {
                    if !reduceTransparency && !TideAppearance.disableGlass {
                        Rectangle().fill(.regularMaterial)
                    }
                    Rectangle().fill(
                        dark ? Color(red: 0.035, green: 0.10, blue: 0.21) : Color(red: 0.92, green: 0.97, blue: 1)
                    )
                    .opacity(reduceTransparency || TideAppearance.disableGlass ? 1 : 0.76)
                    Rectangle().fill(
                        RadialGradient(
                            colors: [.cyan.opacity(0.19), .blue.opacity(0.08), .clear],
                            center: .center, startRadius: 0, endRadius: proxy.size.height * 0.65))
                    shape.strokeBorder(border, lineWidth: 5).padding(10).blur(radius: 9).opacity(0.55)
                    shape.strokeBorder(border, lineWidth: 2).padding(10)
                    VStack(spacing: compact ? 5 : 10) {
                        DropEmblem(time: time, color: blue)
                            .frame(width: compact ? 200 : 280, height: compact ? 115 : 164)
                        Text("Drop to add transfers")
                            .font(.system(size: compact ? 21 : 26, weight: .bold, design: .rounded))
                        Text("Torrent files and magnet links")
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(.primary.opacity(0.82))
                    }
                    .padding(.bottom, compact ? 10 : 24)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// One clock drives the floating arrow, the water inside it and the ripples below.
private struct DropEmblem: View {
    let time: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let side = proxy.size.height * 0.63
            let phase = time * .pi
            let surface = proxy.size.height * 0.79
            let tile = RoundedRectangle(cornerRadius: side * 0.285, style: .continuous)
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let t = (time / 2.4 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    Ellipse()
                        .stroke(color.opacity(0.6 * (1 - t)), lineWidth: 1.5)
                        .frame(width: side * (0.72 + 1.9 * t), height: side * (0.14 + 0.38 * t))
                }
                .position(x: proxy.size.width / 2, y: surface)
                ZStack {
                    LinearGradient(
                        colors: [Color(red: 0.1, green: 0.72, blue: 1), Color(red: 0, green: 0.28, blue: 0.78)],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                    Canvas { context, size in
                        for layer in 0..<3 {
                            var wave = Path()
                            wave.move(to: CGPoint(x: 0, y: size.height))
                            for x in 0...48 {
                                let u = Double(x) / 48
                                let angle = u * 5 + phase * (layer == 1 ? -0.75 : 0.6) + Double(layer) * 2
                                let y = 0.45 + Double(layer) * 0.14 + sin(angle) * 0.075
                                wave.addLine(to: CGPoint(x: u * size.width, y: y * size.height))
                            }
                            wave.addLine(to: CGPoint(x: size.width, y: size.height))
                            context.fill(wave, with: .color(Color(red: 0, green: 0.22, blue: 0.8).opacity(0.45)))
                            context.stroke(wave, with: .color(.white.opacity(0.45)), lineWidth: 1)
                        }
                    }
                    Image(systemName: "arrow.down")
                        .font(.system(size: side * 0.52, weight: .bold, design: .rounded))
                        .foregroundStyle(.white).shadow(color: .indigo.opacity(0.6), radius: 3, y: 2)
                }
                .frame(width: side, height: side)
                .clipShape(tile)
                .overlay(tile.strokeBorder(.white.opacity(0.58), lineWidth: 1.5))
                .shadow(color: .blue.opacity(0.4), radius: 12, y: 6)
                .position(x: proxy.size.width / 2, y: surface - side * (0.65 + 0.05 * sin(phase)))
            }
        }.accessibilityHidden(true)
    }
}

private struct DropRipple: View {
    let center: CGPoint
    let start: Date

    var body: some View {
        TimelineView(.animation) { tick in
            Canvas { context, size in
                let elapsed = tick.date.timeIntervalSince(start)
                for delay in [0.0, 0.1] {
                    let t = (elapsed - delay) / 0.6
                    guard t >= 0, t < 1 else { continue }
                    let radius = (1 - pow(1 - t, 2)) * min(245, size.width * 0.46)
                    let ring = Path(
                        ellipseIn: CGRect(
                            x: center.x - radius, y: center.y - radius,
                            width: radius * 2, height: radius * 2))
                    context.opacity = pow(1 - t, 1.5)
                    context.stroke(ring, with: .color(.blue.opacity(0.24)), lineWidth: 18 * (1 - t))
                    context.stroke(ring, with: .color(.cyan), lineWidth: 3 * (1 - t))
                }
            }
        }.accessibilityHidden(true)
    }
}
