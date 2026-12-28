import SwiftUI

struct MainView: View {
    @ObservedObject var store: Store
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @State private var deleteTarget: Transfer?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                background.ignoresSafeArea()
                if store.showingSettings {
                    SettingsView(store: store)
                        .onExitCommand { store.showingSettings = false }
                        .transition(reduceMotion ? .identity : .move(edge: .trailing).combined(with: .opacity))
                } else if store.phase != .running && !store.license.allowsTransfers() {
                    ActivationView(store: store).padding(20).panel().frame(maxWidth: 450).padding()
                } else {
                    switch store.phase {
                    case .review: ReviewView(store: store)
                    case .starting: ProgressView("Starting Tide…")
                    case .failed(let reason):
                        VStack(spacing: 12) {
                            Text("Couldn’t start Tide").font(.title2.bold())
                            Text(reason).foregroundStyle(.primary.opacity(0.84))
                            Button("Try Again", action: store.start)
                        }.padding()
                    case .running:
                        VStack(spacing: 0) {
                            if License.site != nil && store.license != .activated {
                                Button(store.license.allowsTransfers() ? "Free trial · Activate Tide…" : "Trial ended · Activate Tide…") {
                                    store.showingSettings = true
                                }.buttonStyle(.link).padding(.bottom, 8)
                            }
                            if store.update.showInTransfers {
                                UpdateRow(store: store).padding(.horizontal, 22).padding(.bottom, 10)
                            }
                            if store.transfers.isEmpty {
                                EmptyViewContent(store: store, short: proxy.size.height < 410)
                            } else {
                                transfers(compact: proxy.size.width < 580, short: proxy.size.height < 380)
                            }
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: store.showingSettings)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .overlay(alignment: .bottom) {
                if store.notice != nil || store.pending > 0 {
                    notice.padding(.horizontal, 16).padding(.bottom, 16)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: store.notice)
            .modifier(TorrentDropTarget(add: store.add))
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
            let opaque = reduceTransparency || TideAppearance.disableGlass
            ZStack(alignment: .bottom) {
                if !opaque { MaterialView() }
                LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom).opacity(opaque ? 1 : 0.85)
                if let wave = Resources.wave {
                    Image(nsImage: wave).resizable()
                        .frame(width: proxy.size.width, height: min(260, proxy.size.height * 0.35))
                        .opacity(
                            store.showingSettings
                                ? 0.5 : store.phase != .running ? 0.25 : store.transfers.isEmpty ? 0.94 : 0.62
                        )
                        .accessibilityHidden(true)
                }
            }
        }.allowsHitTesting(false)
    }

    private var notice: some View {
        HStack(spacing: 8) {
            if let message = store.notice {
                Image(systemName: store.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(
                        store.isError ? TideAppearance(scheme: scheme).error : TideAppearance(scheme: scheme).upload)
                Text(message).lineLimit(2).help(message)
            } else {
                ProgressView().controlSize(.small)
                Text(store.pending == 1 ? "Adding transfer…" : "Adding \(store.pending) transfers…")
            }
        }
        .fontWeight(.medium).padding(.horizontal, 16).padding(.vertical, 10)
        .panel(radius: 40)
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
            TransferHeader(visible: visible.count, total: store.transfers.count, filter: $store.filter)
                .padding(.horizontal, inset + 3)
            if visible.isEmpty {
                Spacer()
                Text("No \(store.filter.rawValue.lowercased()) transfers").font(.headline).foregroundStyle(
                    .primary.opacity(0.84))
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

private struct TransferHeader: View {
    let visible: Int
    let total: Int
    @Binding var filter: TransferFilter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filterHovered = false

    var body: some View {
        let filtered = filter != .all
        let count = filtered ? "\(visible) of \(total)" : "\(total)"
        let accent = TideAppearance(scheme: scheme).download
        HStack {
            HStack(spacing: 7) {
                Text("Transfers").font(.system(size: 16, weight: .semibold))
                Text(count)
                    .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7).frame(minWidth: 22, minHeight: 20)
                    .background(accent.opacity(scheme == .dark ? 0.14 : 0.08), in: Capsule())
                    .overlay(Capsule().strokeBorder(accent.opacity(0.20), lineWidth: 0.5))
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: count)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer()
            Menu {
                Picker("Status", selection: $filter) {
                    ForEach(TransferFilter.allCases, id: \.self) { status in
                        Text(status.rawValue).tag(status)
                    }
                }.pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease").fontWeight(.semibold)
                    Text(filtered ? filter.rawValue : "Filter")
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.7)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(filtered ? accent : .primary)
                .padding(.horizontal, 12).frame(height: 28)
                .background(.primary.opacity(filterHovered ? 0.08 : 0), in: Capsule())
                .panel(radius: 14, tint: filtered ? accent : nil)
                .contentShape([.interaction, .focusEffect], Capsule())
            }
            .menuStyle(.button).menuIndicator(.hidden)
            .buttonStyle(.plain).fixedSize()
            .onHover { filterHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: filterHovered)
            .accessibilityLabel("Filter transfers")
            .accessibilityValue(filter.rawValue)
            .help("Filter transfers by status")
        }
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
            Text("Drop .torrent files anywhere in this window.").font(.system(size: 14)).foregroundStyle(
                .primary.opacity(0.84))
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
