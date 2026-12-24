import SwiftUI

func bytes(_ n: UInt64) -> String {
    if n < 1000 { return "\(n) B" }
    var value = Double(n)
    var unit = "B"
    for next in ["KB", "MB", "GB", "TB", "PB", "EB"] where value >= 1000 {
        value /= 1000
        unit = next
    }
    return value.formatted(.number.precision(.fractionLength(0...(value < 100 ? 1 : 0)))) + " " + unit
}

struct RateCard: View {
    let samples: [UInt64]
    let upload: Bool
    let short: Bool
    @Environment(\.colorScheme) var scheme

    var body: some View {
        let peak = samples.max() ?? 0
        let palette = TideAppearance(scheme: scheme)
        let color = upload ? palette.upload : palette.download
        let speed = bytes(samples.last ?? 0) + "/s"
        let title = upload ? "Upload" : "Download"
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(title, systemImage: upload ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                    .font(.body.weight(.semibold)).foregroundStyle(color)
                Spacer(minLength: 4)
                Text(speed).font(.system(size: short ? 15 : 19, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }.lineLimit(1).minimumScaleFactor(0.75)
            Canvas { context, size in
                let baseline = size.height - 1
                var line = Path()
                line.move(to: CGPoint(x: 0, y: baseline))
                line.addLine(to: CGPoint(x: size.width, y: baseline))
                context.stroke(line, with: .color(color.opacity(0.22)), lineWidth: 1)
                guard !samples.isEmpty else { return }
                let step = size.width / CGFloat(SpeedHistory.count - 1)
                let start = size.width - CGFloat(samples.count - 1) * step
                var graph = Path()
                for (i, sample) in samples.enumerated() {
                    let y = baseline - (baseline - 2) * CGFloat(sample) / CGFloat(max(1, peak))
                    let point = CGPoint(x: start + CGFloat(i) * step, y: y)
                    if i == 0 { graph.move(to: point) } else { graph.addLine(to: point) }
                }
                context.stroke(graph, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                graph.addLine(to: CGPoint(x: size.width, y: baseline))
                graph.addLine(to: CGPoint(x: start, y: baseline))
                graph.closeSubpath()
                context.fill(
                    graph,
                    with: .linearGradient(
                        Gradient(colors: [color.opacity(0.34), color.opacity(0.025)]),
                        startPoint: .zero, endPoint: CGPoint(x: 0, y: baseline)))
            }.frame(height: short ? 15 : 43)
        }
        .padding(.horizontal, 14).padding(.vertical, short ? 9 : 13).panel()
        .help("Peak over the last minute: \(bytes(peak))/s")
        .accessibilityElement(children: .combine)
    }
}

struct TransferRow: View {
    let transfer: Transfer
    let compact: Bool
    let busy: Bool
    let action: (Store.Action) -> Void
    let confirmDelete: () -> Void
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var scheme
    @State private var hovered = false
    @State private var hoveredControl: String?

    private var tint: Color {
        let palette = TideAppearance(scheme: scheme)
        return switch transfer.status {
        case .paused: .primary.opacity(0.86)
        case .seeding: palette.upload
        case .error: palette.error
        default: palette.download
        }
    }

    private var status: String {
        let percent = transfer.progress.formatted(.percent.precision(.fractionLength(0)))
        switch transfer.status {
        case .paused: return transfer.finished ? "Paused · 100%" : "Paused · \(percent)"
        case .downloading: return percent
        case .seeding: return "↑ Seeding"
        default: return transfer.status.rawValue
        }
    }

    private var details: String {
        if let error = transfer.error { return error }
        var values = [
            transfer.finished
                ? bytes(transfer.totalBytes)
                : "\(bytes(transfer.doneBytes)) of \(bytes(transfer.totalBytes))"
        ]
        if let remaining = transfer.remaining { values.append(remaining + " left") }
        if transfer.status == .downloading { values.append("↓ " + bytes(transfer.downBps) + "/s") }
        if transfer.status == .seeding || transfer.upBps > 0 { values.append("↑ " + bytes(transfer.upBps) + "/s") }
        if transfer.status == .downloading || transfer.status == .seeding {
            values.append(transfer.peers == 1 ? "1 peer" : "\(transfer.peers) peers")
        }
        return values.joined(separator: "  ·  ")
    }

    private var icon: (String, Color) {
        let dark = scheme == .dark
        let palette = TideAppearance(scheme: scheme)
        return switch URL(fileURLWithPath: transfer.path).pathExtension.lowercased() {
        case "mov", "mp4", "mkv", "avi", "webm":
            ("film", dark ? Color(red: 0.86, green: 0.74, blue: 1) : Color(red: 0.37, green: 0.12, blue: 0.64))
        case "zip", "rar", "tar", "gz", "7z":
            ("shippingbox", dark ? Color(red: 1, green: 0.78, blue: 0.46) : Color(red: 0.5, green: 0.22, blue: 0))
        case "iso", "dmg": ("opticaldisc", palette.download)
        case "mp3", "aac", "flac", "wav": ("waveform", palette.error)
        case "": ("folder", palette.download)
        default: ("doc", palette.upload)
        }
    }

    var body: some View {
        let paused = transfer.status == .paused
        HStack(spacing: compact ? 10 : 15) {
            if !compact {
                Image(systemName: icon.0).font(.system(size: 19, weight: .medium)).foregroundStyle(icon.1)
                    .frame(width: 38, height: 38)
                    .panel(radius: 11, tint: icon.1)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(transfer.name).font(.system(size: 14, weight: .semibold))
                        .truncationMode(.middle).lineLimit(1).help(transfer.name)
                    Spacer(minLength: 4)
                    Text(status).foregroundStyle(tint).fontWeight(.medium).monospacedDigit().fixedSize()
                }
                ProgressBar(fraction: transfer.progress, tint: tint)
                    .animation(reduceMotion ? nil : .linear(duration: 0.32), value: transfer.progress)
                Text(details).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(
                    transfer.status == .error ? tint : Color.primary.opacity(0.84)
                )
                .lineLimit(compact ? 2 : 1).help(details)
            }.accessibilityElement(children: .combine)
            HStack(spacing: compact ? 0 : 4) {
                control(paused ? "Resume" : "Pause", paused ? "play.fill" : "pause.fill") {
                    action(paused ? .resume : .pause)
                }
                control("Show in Finder", "magnifyingglass") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: transfer.path)])
                }
                control("Remove transfer. Option-click to delete files…", "xmark") {
                    if NSEvent.modifierFlags.contains(.option) {
                        confirmDelete()
                    } else {
                        action(.remove(delete: false))
                    }
                }
            }.disabled(busy)
        }
        .padding(.horizontal, compact ? 12 : 16).padding(.vertical, 14)
        .panel()
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.blue.opacity(hovered ? 0.26 : 0)))
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .contextMenu {
            Button(paused ? "Resume" : "Pause") { action(paused ? .resume : .pause) }
            Divider()
            Button("Remove and Keep Files") { action(.remove(delete: false)) }
            Button("Delete Files…", role: .destructive, action: confirmDelete)
        }
    }

    private func control(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.94))
                .frame(width: 29, height: 29)
                .background(.primary.opacity(hoveredControl == symbol ? 0.13 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { inside in hoveredControl = inside ? symbol : nil }
        .help(label).accessibilityLabel(label)
    }
}

struct ProgressBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { bar in
            Capsule().fill(.primary.opacity(0.16))
                .overlay(alignment: .leading) {
                    Capsule().fill(tint).frame(width: bar.size.width * fraction)
                }
        }.frame(height: 5)
    }
}
