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

    private func transferHeader(visible: Int) -> some View {
        let total = store.transfers.count
        let filtered = store.filter != .all
        let count = filtered ? "\(visible) of \(total)" : "\(total)"
        return HStack(spacing: 8) {
            Text("Transfers").font(.system(size: 16, weight: .semibold))
            Text(count).monospacedDigit().fontWeight(.medium)
                .foregroundStyle(.primary.opacity(0.84))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(.primary.opacity(0.10), in: Capsule())
            Spacer()
            Menu {
                Picker("Status", selection: $store.filter) {
                    ForEach(TransferFilter.allCases, id: \.self) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }.pickerStyle(.inline).labelsHidden()
            } label: {
                Label(
                    filtered ? store.filter.rawValue : "Filter",
                    systemImage: filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease"
                )
                .fontWeight(.medium)
            }
            .menuStyle(.borderlessButton).fixedSize()
            .foregroundStyle(filtered ? TideAppearance(scheme: scheme).download : .primary)
            .accessibilityLabel("Filter transfers")
            .accessibilityValue(store.filter.rawValue)
            .help("Filter transfers by status")
        }
        .frame(minHeight: 24)
    }

    private func transfers(compact: Bool, short: Bool) -> some View {
        let inset: CGFloat = compact ? 12 : 20
        let visible = store.transfers.filter(store.filter.includes)
        return VStack(spacing: short ? 9 : 14) {
            HStack(spacing: 12) {
                RateCard(samples: store.history.down, upload: false, short: short)
                RateCard(samples: store.history.up, upload: true, short: short)
            }.padding(.horizontal, inset)
            transferHeader(visible: visible.count)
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
