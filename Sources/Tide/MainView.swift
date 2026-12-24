import SwiftUI

struct MainView: View {
    @ObservedObject var store: Store
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @State private var dropping = false
    @State private var deleteTarget: Transfer?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                background.ignoresSafeArea()
                switch store.phase {
                case .review: ReviewView(store: store)
                case .starting: ProgressView("Starting Tide…")
                case .failed(let reason):
                    VStack(spacing: 12) {
                        Text("Couldn’t start Tide").font(.title2.bold())
                        Text(reason).foregroundStyle(.secondary)
                        Button("Try Again", action: store.start)
                    }.padding()
                case .running:
                    VStack(spacing: 0) {
                        if let version = store.ready {
                            HStack {
                                Text("Tide \(version) is ready.")
                                Spacer()
                                Button("Restart to Update", action: store.restart).buttonStyle(.borderedProminent)
                            }.padding(.horizontal, 22).padding(.bottom, 8)
                        }
                        if store.transfers.isEmpty {
                            EmptyViewContent(store: store, short: proxy.size.height < 410)
                        } else {
                            transfers(compact: proxy.size.width < 580, short: proxy.size.height < 380)
                        }
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .overlay(alignment: .bottom) {
                if store.notice != nil || store.pending > 0 {
                    notice.padding(.horizontal, 16).padding(.bottom, 16)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: store.notice)
            .overlay {
                if dropping {
                    RoundedRectangle(cornerRadius: 16).strokeBorder(Color.accentColor, lineWidth: 3)
                        .background(Color.accentColor.opacity(0.10)).allowsHitTesting(false)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                let sources = urls.compactMap { Source($0.absoluteString) }
                store.add(sources)
                return !sources.isEmpty
            } isTargeted: {
                dropping = $0
            }
        }
        .alert(
            "Delete “\(deleteTarget?.name ?? "")”?",
            isPresented: Binding(
                get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }
            ), presenting: deleteTarget
        ) { item in
            Button("Cancel", role: .cancel) {}
            Button("Delete Files", role: .destructive) { store.perform(.remove(delete: true), on: item) }
        } message: { _ in
            Text("This removes the transfer and permanently deletes its downloaded files.")
        }
    }

    private var background: some View {
        GeometryReader { proxy in
            let dark = scheme == .dark
            let colors =
                dark
                ? [Color(red: 0.074, green: 0.11, blue: 0.17), Color(red: 0.025, green: 0.08, blue: 0.19)]
                : [Color(red: 0.977, green: 0.985, blue: 1), Color(red: 0.84, green: 0.92, blue: 1)]
            let opaque = reduceTransparency || ProcessInfo.processInfo.environment["TIDE_NO_GLASS"] != nil
            ZStack(alignment: .bottom) {
                if !opaque { MaterialView() }
                LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom).opacity(opaque ? 1 : 0.85)
                if let wave = Resources.wave {
                    Image(nsImage: wave).resizable()
                        .frame(width: proxy.size.width, height: min(260, proxy.size.height * 0.35))
                        .opacity(store.phase != .running ? 0.25 : store.transfers.isEmpty ? 0.94 : 0.62)
                        .accessibilityHidden(true)
                }
            }
        }.allowsHitTesting(false)
    }

    private var notice: some View {
        HStack(spacing: 8) {
            if let message = store.notice {
                Image(systemName: store.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(store.isError ? Color.orange : .green)
                Text(message).lineLimit(2).help(message)
            } else {
                ProgressView().controlSize(.small)
                Text(store.pending == 1 ? "Adding transfer…" : "Adding \(store.pending) transfers…")
            }
        }
        .fontWeight(.medium).padding(.horizontal, 16).padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule()).shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        .accessibilityElement(children: .combine)
    }

    private func transfers(compact: Bool, short: Bool) -> some View {
        let inset: CGFloat = compact ? 12 : 20
        let visible = store.transfers.filter(store.filter.includes)
        return VStack(spacing: short ? 9 : 14) {
            HStack(spacing: 12) {
                RateCard(samples: store.history.down, upload: false, short: short)
                RateCard(samples: store.history.up, upload: true, short: short)
            }.padding(.horizontal, inset)
            HStack {
                Picker("Show", selection: $store.filter) {
                    ForEach(TransferFilter.allCases, id: \.self) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 375)
                if !compact {
                    Spacer()
                    Text(store.transfers.count == 1 ? "1 transfer" : "\(store.transfers.count) transfers")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            }.padding(.horizontal, inset)
            if visible.isEmpty {
                Spacer()
                Text("No \(store.filter.rawValue.lowercased()) transfers").font(.headline).foregroundStyle(.secondary)
                Button("Show All") { store.filter = .all }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(visible) { item in
                            TransferRow(
                                transfer: item, compact: compact, busy: store.busy.contains(item.id),
                                action: { store.perform($0, on: item) }, confirmDelete: { deleteTarget = item })
                        }
                    }.padding(.horizontal, inset).padding(.bottom, 22).padding(.top, 1)
                }.id(store.filter)
            }
        }.padding(.top, 5)
    }
}

private struct MaterialView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26, *) { return NSGlassEffectView() }
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .underWindowBackground
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct EmptyViewContent: View {
    @ObservedObject var store: Store
    let short: Bool

    var body: some View {
        VStack(spacing: short ? 7 : 12) {
            if let art = Resources.download {
                Image(nsImage: art).resizable().scaledToFit().frame(height: short ? 86 : 148)
                    .accessibilityHidden(true)
            }
            Text("No transfers yet").font(.system(size: short ? 22 : 27, weight: .bold))
            Text("Drop .torrent files anywhere in this window.").font(.system(size: 14)).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button(action: store.paste) {
                    Label("Paste Magnet", systemImage: "link")
                    Text("⌘V").opacity(0.76)
                }.buttonStyle(.borderedProminent)
                Button(action: store.chooseFiles) {
                    Label("Open Torrent", systemImage: "doc.badge.plus")
                    Text("⌘O").opacity(0.7)
                }.buttonStyle(.bordered)
            }.controlSize(.large).padding(.top, short ? 4 : 10)
        }.padding(.bottom, short ? 24 : 62).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
