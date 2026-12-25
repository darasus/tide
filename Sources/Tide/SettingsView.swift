import SwiftUI

struct NetworkOptions: View {
    @Binding var settings: Settings
    let review: Bool

    var body: some View {
        option("Keep seeding when done", "Share completed files until you pause them.", $settings.keepSeeding)
        if !review { Divider() }
        option(
            "Accept incoming connections",
            "Ask your router to forward port \(String(settings.port)) via UPnP."
                + (review ? "" : " Restart to apply changes."),
            $settings.acceptIncoming)
        if License.site != nil {
            if !review { Divider() }
            option(
                "Check automatically for updates", "After activation, download signed updates from Tide. You choose when to install.",
                $settings.autoUpdate)
        }
    }

    private func option(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.primary.opacity(0.84)).fixedSize(
                    horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch)
    }
}

struct ReviewView: View {
    @ObservedObject var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                if License.site != nil && store.license != .activated {
                    ActivationView(store: store).padding(14).panel()
                }
                Text("Before you connect").font(.largeTitle.bold())
                Text(
                    "Tide uses BitTorrent. Peers, trackers and discovery services can see your IP address and torrent identifiers. Discovery can run even when no transfers are active."
                )
                Text(
                    "Files can upload while downloading, even with seeding off. Only share content you have permission to receive and redistribute."
                )
                VStack(spacing: 16) {
                    NetworkOptions(settings: $store.settings, review: true)
                }.padding(18).panel()
                Text("Starting Tide resumes active transfers. You can change these choices in Settings.")
                    .foregroundStyle(.primary.opacity(0.84))
                HStack {
                    Button("Privacy and Use") { Resources.open("Privacy.txt") }
                    Spacer()
                    Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut(.cancelAction)
                    Button("Start Tide", action: store.start).keyboardShortcut(.defaultAction)
                }.controlSize(.large)
            }.font(.system(size: 14)).padding(.horizontal, 28).padding(.vertical, 16)
                .frame(maxWidth: 720)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                if store.license == .activated {
                    UpdateRow(store: store)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Tide \(Updater.version)").font(.headline)
                        Text(store.license == .community ? "Built from source" : "Activate Tide to receive signed updates.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }.padding(12).panel().frame(maxWidth: 650).padding(.horizontal, 20).padding(.top, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if License.site != nil {
                        settingsGroup("License") { ActivationView(store: store) }
                    }
                    settingsGroup("Downloads") {
                        HStack(spacing: 12) {
                            Text("Save to")
                            Spacer(minLength: 4)
                            Text(store.settings.downloadDir).truncationMode(.middle).lineLimit(1)
                                .help(store.settings.downloadDir)
                            Button("Choose…", action: store.chooseFolder).fixedSize()
                        }
                        Divider()
                        limit("Download limit", $store.settings.downloadLimit, [1_000_000, 5_000_000, 20_000_000])
                        Divider()
                        limit("Upload limit", $store.settings.uploadLimit, [100_000, 1_000_000, 5_000_000])
                    }
                    settingsGroup(License.site == nil ? "Sharing" : "Sharing and updates") {
                        NetworkOptions(settings: $store.settings, review: false)
                    }
                }
                .frame(maxWidth: 650)
                .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 16)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).padding(.leading, 6).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10, content: content)
                .padding(14).panel()
        }
    }

    private func limit(_ title: String, _ value: Binding<UInt32?>, _ presets: [UInt32]) -> some View {
        let choices = Set(presets + [value.wrappedValue].compactMap { $0 }).sorted()
        return HStack {
            Text(title)
            Spacer()
            Picker(title, selection: value) {
                Text("Unlimited").tag(UInt32?.none)
                ForEach(choices, id: \.self) { speed in
                    Text(bytes(UInt64(speed)) + "/s").tag(Optional(speed))
                }
            }.labelsHidden().frame(width: 128)
        }
    }
}

struct ActivationView: View {
    @ObservedObject var store: Store
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.license == .activated {
                Label("Tide is activated on this Mac", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green).fontWeight(.medium)
                Text("\(store.connected) of 5 devices connected · Checked every five minutes")
                    .font(.callout).foregroundStyle(.secondary)
                if let error = store.activationError { Text(error).foregroundStyle(.orange) }
            } else if let site = License.site {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        if case .trial(let end) = store.license {
                            Text(end > Date() ? "Trial ends \(end.formatted(date: .abbreviated, time: .omitted))" : "Your trial has ended")
                                .font(.headline)
                        } else {
                            Text("Activate Tide").font(.headline)
                        }
                        Text("One key for up to five devices at once.").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link("Buy Tide · €9.99", destination: URL(string: "#buy", relativeTo: site) ?? site).buttonStyle(.bordered)
                }
                if store.canReconnect {
                    Button("Reconnect this Mac") { store.reconnect() }.disabled(store.activating)
                }
                HStack {
                    SecureField("Activation key", text: $key)
                        .onSubmit { store.activate(key) }
                    Button(store.activating ? "Activating…" : "Activate") { store.activate(key) }
                        .buttonStyle(.borderedProminent)
                        .disabled(key.isEmpty || store.activating)
                }
                if let error = store.activationError {
                    Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onChange(of: store.license) { _ in key = "" }
    }
}

struct UpdateRow: View {
    @ObservedObject var store: Store
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 12) {
            switch store.update {
            case .idle, .current, .failed:
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tide \(Updater.version)").font(.headline)
                    Group {
                        switch store.update {
                        case .current: Text("Tide is up to date.")
                        case .failed(let reason): Text(reason).foregroundStyle(TideAppearance(scheme: scheme).error)
                        default: Text(store.phase == .running ? "Software Update" : "Start Tide to check for updates.")
                        }
                    }.font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button("Check for Updates", action: store.checkUpdates)
                    .disabled(store.phase != .running).fixedSize()
            case .checking:
                busy("Checking for updates…")
            case .downloading(let version, let received, let total):
                if let total, total > 0 {
                    let fraction = min(Double(received) / Double(total), 1)
                    VStack(spacing: 6) {
                        HStack {
                            Text("Downloading Tide \(version)").fontWeight(.medium)
                            Spacer()
                            Text("\(Int(fraction * 100))%").monospacedDigit()
                        }
                        ProgressBar(fraction: fraction, tint: TideAppearance(scheme: scheme).download)
                            .accessibilityRepresentation {
                                ProgressView("Update download", value: fraction)
                            }
                    }
                } else {
                    busy("Downloading Tide \(version) · \(bytes(UInt64(received)))")
                }
            case .verifying(let version):
                busy("Verifying Tide \(version)…")
            case .ready(let prepared):
                Text("Tide \(prepared.version) is ready.").fontWeight(.medium)
                Spacer(minLength: 0)
                Button("Update and Restart", action: store.installUpdate).buttonStyle(.borderedProminent).fixedSize()
            case .installing:
                busy("Installing update…")
            case .installed:
                Text("Update installed.")
                Spacer()
                Button("Restart Tide", action: store.restart).buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func busy(_ label: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(label).fontWeight(.medium)
        }
    }
}
