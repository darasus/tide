import SwiftUI

struct NetworkOptions: View {
    @Binding var settings: Settings
    let review: Bool

    var body: some View {
        option("Keep seeding when done", "Share completed files until you pause them.", $settings.keepSeeding)
        option(
            "Accept incoming connections",
            "Ask your router to forward port \(String(settings.port)) via UPnP."
                + (review ? "" : " Restart to apply changes."),
            $settings.acceptIncoming)
        option(
            "Check automatically for updates", "Check GitHub and install signed updates in the background.",
            $settings.autoUpdate)
    }

    private func option(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch)
    }
}

struct ReviewView: View {
    @ObservedObject var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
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
                    .foregroundStyle(.secondary)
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
        Form {
            Section("Downloads") {
                HStack(spacing: 12) {
                    Text("Save to")
                    Spacer(minLength: 4)
                    Text(store.settings.downloadDir).truncationMode(.middle).lineLimit(1)
                        .help(store.settings.downloadDir)
                    Button("Choose…", action: store.chooseFolder).fixedSize()
                }
                limit("Download limit", $store.settings.downloadLimit, [1_000_000, 5_000_000, 20_000_000])
                limit("Upload limit", $store.settings.uploadLimit, [100_000, 1_000_000, 5_000_000])
            }
            Section("Sharing and updates") {
                NetworkOptions(settings: $store.settings, review: false)
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Tide \(Updater.version)").fontWeight(.medium)
                        Text(store.phase == .running ? store.updateStatus : "Start Tide to check for updates.")
                            .foregroundStyle(.secondary).font(.callout)
                    }
                    Spacer()
                    if store.ready != nil {
                        Button("Restart to Update", action: store.restart)
                    } else {
                        if store.checking { ProgressView().controlSize(.small) }
                        Button("Check Now", action: store.checkUpdates)
                            .disabled(store.phase != .running || store.checking)
                    }
                }
            }
        }.formStyle(.grouped).frame(width: 510, height: 490)
    }

    private func limit(_ title: String, _ value: Binding<UInt32?>, _ presets: [UInt32]) -> some View {
        let choices = Set(presets + [value.wrappedValue].compactMap { $0 }).sorted()
        return Picker(title, selection: value) {
            Text("Unlimited").tag(UInt32?.none)
            ForEach(choices, id: \.self) { speed in
                Text(bytes(UInt64(speed)) + "/s").tag(Optional(speed))
            }
        }
    }
}
