import AppKit
import Combine

@MainActor
final class Store: ObservableObject {
    enum Phase: Equatable {
        case review, starting, running
        case failed(String)
    }
    @Published private(set) var phase: Phase = .review
    @Published var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            do { try settings.save(to: settingsURL) } catch {
                show("Couldn’t save settings. \(error.localizedDescription)", error: true)
            }
            engine?.limits(settings)
        }
    }
    @Published private(set) var transfers: [Transfer] = []
    @Published private(set) var history = SpeedHistory()
    @Published private(set) var busy = Set<String>()
    @Published private(set) var pending = 0
    @Published var filter = TransferFilter.all
    @Published private(set) var notice: String?
    @Published private(set) var isError = false
    @Published var showingSettings = false
    @Published private(set) var update: Updater.State = .idle

    @Published private(set) var license = License.community
    @Published private(set) var activating = false
    @Published var activationError: String?
    @Published private(set) var connected = 0
    @Published private(set) var canReconnect = false
    private var key: String?
    private var device: UUID?
    private var session = UUID()
    private var expiry: ContinuousClock.Instant?
    private var nextCheck = ContinuousClock.now
    private var heartbeat: Task<Void, Never>?
    private var polling: Task<Void, Never>?
    private var checks: Task<Void, Never>?
    private var stopping = false
    private var engine: Engine?
    private var queued: [Source] = []
    private var seeds = SeedPolicy()
    private var dismiss: Task<Void, Never>?
    private let settingsURL: URL
    private let isolatedRoot: URL?

    init(isolatedRoot: URL? = nil) {
        self.isolatedRoot = isolatedRoot
        settingsURL = (isolatedRoot ?? URL.applicationSupportDirectory.appendingPathComponent("Tide"))
            .appendingPathComponent("settings.json")
        var defaults = Settings()
        if let isolatedRoot {
            defaults.downloadDir = isolatedRoot.appendingPathComponent("Downloads").path
            defaults.autoUpdate = false
        }
        settings = (try? Settings.load(from: settingsURL)) ?? defaults
    }

    func launch() {
        if let site = License.site {
            do {
                if isolatedRoot == nil { key = try ActivationKey(site: site).read() }
                if key != nil {
                    license = .unavailable
                    reconnect()
                    return
                }
                license = try License.trial(
                    file: settingsURL.deletingLastPathComponent().appendingPathComponent("trial.json"), now: Date()
                )
            } catch {
                license = .unavailable
                activationError = error.localizedDescription
            }
        }
        if settings.networkNoticeSeen && license.allowsTransfers() { start() }
    }

    func reconnect() {
        if let key { activate(key) }
    }

    func activate(_ input: String) {
        guard let site = License.site, !activating, !stopping else { return }
        activating = true
        activationError = nil
        Task {
            defer { activating = false }
            do {
                let value = try License.normalized(input)
                let id = try DeviceLease.identifier(in: settingsURL.deletingLastPathComponent())
                let attempt = UUID()
                let start = ContinuousClock.now
                let lease = try await DeviceLease.send("claim", key: value, device: id, session: attempt)
                do {
                    if stopping { throw CancellationError() }
                    if isolatedRoot == nil { try ActivationKey(site: site).save(value) }
                } catch {
                    _ = try? await DeviceLease.send("release", key: value, device: id, session: attempt)
                    throw error
                }
                device = id
                key = value
                session = attempt
                license = .activated
                canReconnect = false
                update = .idle
                renew(lease, from: start)
                show("Tide activated")
                if settings.networkNoticeSeen && engine == nil { self.start() }
            } catch {
                canReconnect = key != nil
                activationError = error.localizedDescription
            }
        }
    }

    private func renew(_ lease: DeviceLease, from start: ContinuousClock.Instant) {
        connected = lease.connected
        expiry = start.advanced(by: .seconds(lease.leaseSeconds))
        nextCheck = start.advanced(by: .seconds(300))
        activationError = nil
        if heartbeat != nil { return }
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                self?.tick()
            }
        }
    }

    private func tick() {
        guard !stopping, let key, let device, let expiry else { return }
        let now = ContinuousClock.now
        if now >= expiry {
            disconnect("Tide has been offline for 15 minutes. Reconnect to continue.", invalid: false)
            return
        }
        guard now >= nextCheck else { return }
        nextCheck = now.advanced(by: .seconds(300))
        Task { [session] in
            do {
                let lease = try await DeviceLease.send("renew", key: key, device: device, session: session)
                guard !stopping, self.session == session else { return }
                renew(lease, from: now)
            } catch {
                guard !stopping, self.session == session else { return }
                if error is License.InvalidKey || error is DeviceLease.Ended {
                    disconnect(error.localizedDescription, invalid: error is License.InvalidKey)
                } else {
                    activationError = "Offline. Reconnect before this device’s slot expires."
                    nextCheck = .now.advanced(by: .seconds(30))
                }
            }
        }
    }

    private func disconnect(_ reason: String, invalid: Bool) {
        heartbeat?.cancel()
        heartbeat = nil
        expiry = nil
        session = UUID()
        polling?.cancel()
        checks?.cancel()
        engine = nil
        phase = .review
        connected = 0
        license = .unavailable
        activationError = reason
        if invalid {
            if let site = License.site, isolatedRoot == nil { ActivationKey(site: site).remove() }
            key = nil
        }
        canReconnect = key != nil
        showingSettings = true
    }

    func releaseOnQuit() async {
        stopping = true
        heartbeat?.cancel()
        guard expiry != nil, let key, let device else { return }
        engine = nil
        _ = try? await DeviceLease.send("release", key: key, device: device, session: session)
    }

    private func canTransfer() -> Bool {
        guard license.allowsTransfers() else {
            showingSettings = true
            return false
        }
        return true
    }


    func start() {
        guard canTransfer() else { return }
        guard engine == nil, phase != .starting else { return }
        phase = .starting
        Task {
            do {
                let session = try await Task.detached { [settings, isolatedRoot] in
                    try Engine(settings, isolatedRoot: isolatedRoot)
                }.value
                guard license.allowsTransfers(), !stopping else { return }
                engine = session
                settings.networkNoticeSeen = true
                session.limits(settings)
                phase = .running
                refresh(sample: true)
                let waiting = queued
                queued.removeAll()
                if !waiting.isEmpty { add(waiting) }
                scheduleChecks()
                poll()
            } catch { phase = .failed(error.localizedDescription) }
        }
    }

    private func poll() {
        polling = Task { [weak self] in
            while self != nil && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                self?.refresh(sample: true)
            }
        }
    }

    private func refresh(sample: Bool = false) {
        guard let engine else { return }
        do {
            let current = try engine.snapshot()
            if current != transfers {
                transfers = current
                if current.isEmpty {
                    filter = .all
                    history = SpeedHistory()
                }
            }
            if sample && !current.isEmpty { history.sample(current) }
            guard sample else { return }
            for item in seeds.toPause(current, keep: settings.keepSeeding, busy: busy) {
                perform(.pause, on: item)
            }
        } catch { show(error.localizedDescription, error: true) }
    }

    func add(_ sources: [Source]) {
        guard !sources.isEmpty else {
            show("Choose a .torrent file or a magnet link.", error: true)
            return
        }
        guard canTransfer() else { return }
        showingSettings = false
        guard let engine else {
            queued += sources
            return
        }
        for source in sources {
            pending += 1
            Task { [folder = settings.downloadDir] in
                defer {
                    pending -= 1
                    refresh()
                }
                do {
                    try await engine.add(source, folder: folder)
                    filter = .all
                    show("Transfer added")
                } catch { show(error.localizedDescription, error: true) }
            }
        }
    }

    enum Action {
        case pause, resume
        case remove(delete: Bool)
    }

    func perform(_ action: Action, on item: Transfer) {
        if case .resume = action, !canTransfer() { return }
        guard let engine, busy.insert(item.id).inserted else { return }
        Task {
            defer {
                busy.remove(item.id)
                refresh()
            }
            do {
                switch action {
                case .pause:
                    try await engine.pause(item.id)
                    seeds.manual.remove(item.id)
                case .resume:
                    try await engine.resume(item.id)
                    if item.finished { seeds.manual.insert(item.id) }
                case .remove(let delete):
                    try await engine.remove(item.id, delete: delete)
                    seeds.manual.remove(item.id)
                    show(delete ? "Transfer and files removed" : "Transfer removed. Files kept.")
                }
            } catch { show(error.localizedDescription, error: true) }
        }
    }

    func show(_ message: String, error: Bool = false) {
        dismiss?.cancel()
        isError = error
        notice = message
        dismiss = Task { [weak self] in
            try? await Task.sleep(for: .seconds(error ? 6 : 3))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    private func scheduleChecks() {
        guard isolatedRoot == nil, Updater.installed != nil,
            ProcessInfo.processInfo.environment["TIDE_NO_UPDATE"] == nil
        else { return }
        checks = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            while self != nil && !Task.isCancelled {
                if self?.settings.autoUpdate == true { self?.checkUpdates() }
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    func checkUpdates() {
        guard phase == .running, update.canCheck, let key else { return }
        update = .checking
        Task {
            do {
                let bundle = isolatedRoot == nil ? Updater.installed : nil
                let prepared = try await Updater.check(bundle: bundle, key: key) { self.update = $0 }
                update = prepared.map(Updater.State.ready) ?? .current
            } catch let error as License.InvalidKey {
                disconnect(error.localizedDescription, invalid: true)
                update = .failed(error.localizedDescription)
            } catch { update = .failed(error.localizedDescription) }
        }
    }

    func installUpdate() {
        guard case .ready(let prepared) = update else { return }
        update = .installing
        Task {
            do {
                try await Task.detached { try prepared.install() }.value
                update = .installed
                restart()
            } catch {
                update = .failed(error.localizedDescription)
                showingSettings = true
            }
        }
    }

    func restart() {
        guard case .installed = update else { return }
        do { try Updater.restart() } catch { show(error.localizedDescription, error: true) }
    }
}
