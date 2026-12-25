import Foundation
import Testing

@testable import Tide

private func scratch() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    return dir
}

@Test func preferencesSurviveUpgrade() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("settings.json")
    let old =
        #"{"download_dir":"/Volumes/Drive/Files","keep_seeding":true,"accept_incoming":true,"port":51321,"auto_update":false,"download_limit":1000000,"upload_limit":null}"#
    try Data(old.utf8).write(to: file)
    var settings = try Settings.load(from: file)
    #expect(settings.keepSeeding && settings.acceptIncoming && !settings.autoUpdate)
    #expect(settings.port == 51321 && settings.downloadLimit == 1_000_000)
    #expect(settings.downloadDir == "/Volumes/Drive/Files")
    #expect(!settings.networkNoticeSeen)
    settings.networkNoticeSeen = true
    try settings.save(to: file)
    #expect(try Settings.load(from: file) == settings)
    #expect(try String(contentsOf: file, encoding: .utf8).contains("network_notice_seen"))
}

@Test @MainActor func reviewPrecedesImportsAndUpdates() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(isolatedRoot: dir)
    store.showingSettings = true
    store.add([.file("/tmp/missing.torrent")])
    #expect(!store.showingSettings)
    store.launch()
    store.checkUpdates()
    #expect(store.phase == .review && store.pending == 0)
    if case .idle = store.update {} else { Issue.record("Update check began before review") }
    #expect(!store.settings.keepSeeding && !store.settings.acceptIncoming)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
}

@Test func inputHandling() {
    #expect(Source("file:///tmp/one%20two.TORRENT") == .file("/tmp/one two.TORRENT"))
    #expect(Source("/tmp/one.txt") == nil)
    #expect(
        Source.clipboard("word magnet:?xt=abc\nhttps://test.invalid/a.torrent?k=1 https://example.org")
            == [.link("magnet:?xt=abc"), .link("https://test.invalid/a.torrent?k=1")])
}

@Test func historyFilteringAndSeeding() {
    var item = Transfer(
        id: "test", name: "Test", status: .seeding, doneBytes: 100, totalBytes: 100,
        downBps: 10, upBps: 2, peers: 0, error: nil, path: "/test")
    var history = SpeedHistory()
    history.sample([item, item])
    #expect(history.down == [20] && history.up == [4])
    for _ in 1...SpeedHistory.count { history.sample([item]) }
    #expect(history.down.count == 121 && history.up.first == 2)
    history.sample([])
    #expect(history.down.isEmpty && history.up.isEmpty)
    var seeds = SeedPolicy()
    #expect(seeds.toPause([item], keep: false, busy: []) == [item])
    #expect(seeds.toPause([item], keep: true, busy: []).isEmpty)
    seeds.manual.insert(item.id)
    item.status = .starting
    #expect(TransferFilter.downloading.includes(item))
    #expect(seeds.toPause([item], keep: false, busy: []).isEmpty)
    item.status = .seeding
    #expect(seeds.toPause([item], keep: false, busy: []).isEmpty)
    item.status = .paused
    #expect(seeds.toPause([item], keep: false, busy: []).isEmpty)
    item.status = .seeding
    #expect(seeds.toPause([item], keep: false, busy: []) == [item])
}

@Test func releaseMatching() throws {
    let url = "https://tide.s3.eu-north-1.amazonaws.com/releases/1.10.0/Tide-1.10.0-\(Updater.arch).zip"
    let json = """
        {"tag_name":"v1.10.0","assets":[{"name":"Tide-1.10.0-\(Updater.arch).zip","browser_download_url":"\(url)","size":6134309}]}
        """
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let release = try decoder.decode(Updater.Release.self, from: Data(json.utf8))
    #expect(try release.update(from: "1.9.9")?.url.absoluteString == url)
    #expect(try release.update(from: "1.9.9")?.size == 6_134_309)
    #expect(try release.update(from: "1.10.0") == nil)
    #expect(try release.update(from: "2.0.0") == nil)
    #expect(throws: TideError.self) { try Updater.Release(tagName: "v2.0.0", assets: []).update(from: "1.0.0") }
}

private func waitFor(_ status: Transfer.Status, in engine: Engine) async throws -> Transfer {
    for _ in 0..<200 {
        if let item = try engine.snapshot().first, item.status == status { return item }
        try await Task.sleep(for: .milliseconds(25))
    }
    throw TideError("Timed out waiting for \(status). Last snapshot: \(try engine.snapshot())")
}

private func localFixture(_ root: URL) throws -> (URL, URL) {
    let file = root.appendingPathComponent("abc.txt")
    try Data("abc".utf8).write(to: file)
    let torrent = root.appendingPathComponent("test.torrent")
    var metadata = Data("d4:infod6:lengthi3e4:name7:abc.txt12:piece lengthi16384e6:pieces20:".utf8)
    metadata.append(contentsOf: [
        0xa9, 0x99, 0x3e, 0x36, 0x47, 0x06, 0x81, 0x6a, 0xba, 0x3e, 0x25, 0x71, 0x78, 0x50, 0xc2, 0x6c, 0x9c, 0xd0,
        0xd8, 0x9d,
    ])
    metadata.append(Data("ee".utf8))
    try metadata.write(to: torrent)
    return (file, torrent)
}

@Test func isolatedEngineRoundTrip() async throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let (file, torrent) = try localFixture(root)
    var settings = Settings()
    settings.downloadDir = root.path
    let id: String
    do {
        let engine = try Engine(settings, isolatedRoot: root)
        settings.uploadLimit = 100_000
        engine.limits(settings)
        try await engine.add(.file(torrent.path), folder: root.path)
        let item = try await waitFor(.seeding, in: engine)
        id = item.id
        #expect(item.name == "abc.txt" && item.finished && item.path == file.path)
        await #expect(throws: TideError.self) { try await engine.add(.file(torrent.path), folder: root.path) }
        try await engine.pause(id)
        #expect(try engine.snapshot().first?.status == .paused)
    }
    let restored = try Engine(settings, isolatedRoot: root)
    let paused = try await waitFor(.paused, in: restored)
    #expect(paused.id == id)
    try await restored.resume(id)
    _ = try await waitFor(.seeding, in: restored)
    try await restored.remove(id, delete: false)
    #expect(try restored.snapshot().isEmpty)
    #expect(try Data(contentsOf: file) == Data("abc".utf8))
}

@Test @MainActor func queuedTransferPausesOnCompletionAndAllowsManualSeeding() async throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let (file, torrent) = try localFixture(root)
    let store = Store(isolatedRoot: root)
    store.settings.downloadDir = root.path
    store.add([.file(torrent.path)])
    #expect(store.pending == 0 && !store.settings.networkNoticeSeen)
    store.start()
    for _ in 0..<200 {
        if store.transfers.first?.status == .paused && store.busy.isEmpty { break }
        try await Task.sleep(for: .milliseconds(25))
    }
    let item = try #require(store.transfers.first)
    #expect(item.finished && item.status == .paused)
    #expect(try Settings.load(from: root.appendingPathComponent("settings.json")).networkNoticeSeen)
    store.perform(.resume, on: item)
    try await Task.sleep(for: .milliseconds(1200))
    #expect(store.transfers.first?.status == .seeding)
    store.perform(.remove(delete: true), on: item)
    for _ in 0..<200 {
        if store.transfers.isEmpty { break }
        try await Task.sleep(for: .milliseconds(25))
    }
    #expect(store.transfers.isEmpty && !FileManager.default.fileExists(atPath: file.path))
}

@Test func updateProgressRemainsVisibleAndPreventsDuplicateChecks() {
    let inProgress: [Updater.State] = [
        .downloading(version: "2.0.0", received: 10, total: nil),
        .downloading(version: "2.0.0", received: 80, total: 100),
        .verifying("2.0.0"), .installing, .installed,
    ]
    for state in inProgress {
        #expect(state.showInTransfers)
        #expect(!state.canCheck)
    }
    #expect(!Updater.State.checking.canCheck)
    #expect(Updater.State.failed("Download failed").canCheck)
    #expect(Updater.State.current.canCheck)
}

@Test func unsignedUpdateLeavesRunningBundleIntact() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let running = root.appendingPathComponent("Current.app")
    let candidate = root.appendingPathComponent("Tide.app")
    let zip = root.appendingPathComponent("update.zip")
    for folder in [running, candidate] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }
    let marker = running.appendingPathComponent("original")
    try Data("original".utf8).write(to: marker)
    try Data("unsigned".utf8).write(to: candidate.appendingPathComponent("fake"))
    let ditto = Process()
    ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    ditto.arguments = ["-c", "-k", "--keepParent", candidate.path, zip.path]
    try ditto.run()
    ditto.waitUntilExit()
    try #require(ditto.terminationStatus == 0)
    #expect(throws: TideError.self) { _ = try Updater.prepare(zip: zip, version: "2.0.0", for: running) }
    #expect(try String(contentsOf: marker, encoding: .utf8) == "original")
}

@Test func trialPersistsAndEndsAtFourteenDays() throws {
    let dir = try scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("trial.json")
    let now = Date(timeIntervalSinceReferenceDate: 12345)
    let trial = try License.trial(file: file, now: now)
    #expect(try License.trial(file: file, now: now.addingTimeInterval(3600)) == trial)
    #expect(trial.allowsTransfers(at: now.addingTimeInterval(14 * 86400 - 1)))
    #expect(!trial.allowsTransfers(at: now.addingTimeInterval(14 * 86400)))
    #expect(License.community.allowsTransfers())
    #expect(License.activated.allowsTransfers())
    #expect(!License.unavailable.allowsTransfers())
    try Data("invalid".utf8).write(to: file)
    #expect(throws: DecodingError.self) { try License.trial(file: file, now: now) }
}

@Test func activationInputAndDownloadOrigin() throws {
    let key = "TIDE-ABCDEF01-01234567-ABCDEF01-01234567"
    #expect(try License.normalized("  " + key.lowercased() + "\n") == key)
    #expect(throws: TideError.self) { try License.normalized("TIDE-test") }
    let name = "Tide-1.0.0-\(Updater.arch).zip"
    for host in ["example.org", "tide.s3.eu-north-1.amazonaws.com.example.org"] {
        let asset = Updater.Release.Asset(
            name: name, browserDownloadUrl: URL(string: "https://\(host)/releases/1.0.0/\(name)")!, size: nil)
        #expect(throws: TideError.self) {
            try Updater.Release(tagName: "1.0.0", assets: [asset]).update(from: "0.9.9")
        }
    }
}

@Test func deviceIdentitySurvivesRestartsButIsIndependentPerInstall() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let id = try DeviceLease.identifier(in: root)
    #expect(try DeviceLease.identifier(in: root) == id)
    #expect(try DeviceLease.identifier(in: root.appendingPathComponent("other")) != id)
    #expect(DeviceLease.Ended(full: true).localizedDescription.contains("five devices"))
}
