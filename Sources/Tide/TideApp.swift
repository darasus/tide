import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@main
@MainActor
final class TideApp: NSObject, NSApplicationDelegate, NSToolbarDelegate, NSMenuItemValidation {
    static func main() {
        let app = NSApplication.shared
        let delegate = TideApp()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    private let store = Store(
        isolatedRoot: ProcessInfo.processInfo.environment["TIDE_ISOLATED_ROOT"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) })
    private var window: NSWindow?
    private var navigation: AnyCancellable?
    private let backItem = NSToolbarItem.Identifier("back")
    private let settingsItem = NSToolbarItem.Identifier("settings")

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenus()
        let main = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        main.title = "Tide"
        main.isReleasedWhenClosed = false
        main.isRestorable = false
        main.titlebarAppearsTransparent = true
        main.toolbarStyle = .unified
        main.backgroundColor = .clear
        main.isOpaque = false
        main.contentView = NSHostingView(rootView: MainView(store: store))
        main.initialFirstResponder = main.contentView
        main.minSize = NSSize(width: 440, height: 340)
        main.center()
        main.setFrameAutosaveName("Tide Main")
        window = main
        navigation = store.$showingSettings.removeDuplicates().sink { [weak self] inSettings in
            self?.updateToolbar(inSettings: inSettings)
        }
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") }
        if !args.isEmpty { store.add(args.compactMap(Source.init)) }
        showMain()
        store.launch()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        store.add(urls.compactMap { Source($0.absoluteString) })
        showMain()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard store.license == .activated else { return .terminateNow }
        Task {
            await store.releaseOnQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func showMain() {
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
    }

    @objc private func settings() {
        store.showingSettings = true
        showMain()
    }

    @objc private func showTransfers() {
        store.showingSettings = false
        showMain()
    }

    @objc private func check() {
        settings()
        store.checkUpdates()
    }
    @objc private func paste() {
        // The global magnet shortcut also owns ⌘V while editing the license field.
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable {
            editor.paste(nil)
            return
        }
        showMain()
        store.paste()
    }
    @objc private func open() {
        showMain()
        store.chooseFiles()
    }
    @objc private func downloads() {
        let folder = URL(fileURLWithPath: store.settings.downloadDir)
        guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
            NSWorkspace.shared.open(folder)
        else {
            store.show("Choose an available folder in Settings.", error: true)
            return
        }
    }

    @objc private func privacy() { Resources.open("Privacy.txt") }
    @objc private func notices() { Resources.open("Third-Party-Notices.txt") }
    @objc private func rustNotices() { Resources.open("COPYRIGHT-library.html") }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(check) { return store.phase == .running && store.license == .activated }
        if item.action == #selector(settings) { return store.phase != .starting }
        return true
    }

    private func installMenus() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        func add(_ menu: NSMenu, _ title: String, _ selector: Selector, _ key: String = "") {
            menu.addItem(withTitle: title, action: selector, keyEquivalent: key).target = self
        }
        let app = menu("Tide")
        app.addItem(
            withTitle: "About Tide", action: #selector(NSApp.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        add(app, "Settings…", #selector(settings), ",")
        if License.site != nil { add(app, "Check for Updates…", #selector(check)) }
        app.addItem(.separator())
        add(app, "Privacy and Use", #selector(privacy))
        add(app, "Third-Party Notices", #selector(notices))
        add(app, "Rust Library Notices", #selector(rustNotices))
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Tide", action: #selector(NSApp.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Tide", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        let file = menu("File")
        add(file, "Open Torrent…", #selector(open), "o")
        add(file, "Paste Magnet Link", #selector(paste), "v")
        add(file, "Open Download Folder", #selector(downloads))
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let windows = menu("Window")
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        add(windows, "Show Transfers", #selector(showTransfers), "1")
        NSApp.windowsMenu = windows
        NSApp.mainMenu = bar
    }

    private func updateToolbar(inSettings: Bool) {
        window?.title = inSettings ? "Settings" : "Tide"
        let toolbar = NSToolbar(identifier: inSettings ? "Settings" : "Tide")
        toolbar.displayMode = .iconOnly
        toolbar.showsBaselineSeparator = false
        toolbar.delegate = self
        window?.toolbar = toolbar
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbar.identifier == "Settings" ? [backItem, .flexibleSpace] : [.flexibleSpace, settingsItem]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard id == settingsItem || id == backItem else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        let back = id == backItem
        item.isNavigational = back
        item.label = back ? "Back" : "Settings"
        item.toolTip = back ? "Back  ⌘1" : "Settings  ⌘,"
        item.image = NSImage(
            systemSymbolName: back ? "chevron.backward" : "gearshape", accessibilityDescription: item.label)
        item.target = self
        item.action = back ? #selector(showTransfers) : #selector(settings)
        return item
    }
}

@MainActor enum Resources {
    static func url(_ name: String) -> URL {
        if let bundled = Bundle.main.url(forResource: name, withExtension: nil) { return bundled }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        if name.hasSuffix(".svg") { return root.appendingPathComponent("assets/\(name)") }
        return root.appendingPathComponent(name == "Privacy.txt" ? name : "scripts/licenses/README.md")
    }
    @MainActor static func open(_ name: String) { NSWorkspace.shared.open(url(name)) }
    static let wave = NSImage(contentsOf: url("swell.svg"))
    static let download = NSImage(contentsOf: url("download.svg"))
}

extension Store {
    func paste() {
        let sources = Source.clipboard(NSPasteboard.general.string(forType: .string) ?? "")
        guard !sources.isEmpty else {
            show("No magnet link on the clipboard.", error: true)
            return
        }
        add(sources)
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
        panel.prompt = "Add"
        if panel.runModal() == .OK { add(panel.urls.compactMap { Source($0.absoluteString) }) }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: settings.downloadDir)
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { settings.downloadDir = url.path }
    }
}
