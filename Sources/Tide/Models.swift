import Foundation

struct TideError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct Settings: Codable, Equatable, Sendable {
    var downloadDir = URL.downloadsDirectory.path
    var downloadLimit: UInt32?
    var uploadLimit: UInt32?
    var keepSeeding = false
    var acceptIncoming = false
    var port = UInt16.random(in: 49152...65535)
    var autoUpdate = true
    var networkNoticeSeen = false

    init() {}

    // Older builds omit the review flag and may only have a subset of the preferences.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        downloadDir = try c.decodeIfPresent(String.self, forKey: .downloadDir) ?? downloadDir
        downloadLimit = try c.decodeIfPresent(UInt32.self, forKey: .downloadLimit)
        uploadLimit = try c.decodeIfPresent(UInt32.self, forKey: .uploadLimit)
        keepSeeding = try c.decodeIfPresent(Bool.self, forKey: .keepSeeding) ?? keepSeeding
        acceptIncoming = try c.decodeIfPresent(Bool.self, forKey: .acceptIncoming) ?? acceptIncoming
        port = try c.decodeIfPresent(UInt16.self, forKey: .port) ?? port
        autoUpdate = try c.decodeIfPresent(Bool.self, forKey: .autoUpdate) ?? autoUpdate
        networkNoticeSeen = try c.decodeIfPresent(Bool.self, forKey: .networkNoticeSeen) ?? false
    }

    static func load(from url: URL) throws -> Settings {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Self.self, from: Data(contentsOf: url))
    }

    func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

struct Transfer: Identifiable, Decodable, Equatable, Sendable {
    enum Status: String, Decodable {
        case starting = "Starting"
        case downloading = "Downloading"
        case seeding = "Seeding"
        case paused = "Paused"
        case error = "Error"
    }
    let id: String
    let name: String
    var status: Status
    let doneBytes, totalBytes, downBps, upBps: UInt64
    let peers: Int
    let error: String?
    let path: String

    var progress: Double { totalBytes == 0 ? 0 : min(1, Double(doneBytes) / Double(totalBytes)) }
    var finished: Bool { totalBytes > 0 && doneBytes >= totalBytes }
    var remaining: String? {
        guard downBps > 0, doneBytes < totalBytes else { return nil }
        let seconds = (totalBytes - doneBytes) / downBps
        switch seconds {
        case 0..<60: return "\(seconds)s"
        case 60..<3600: return "\(seconds / 60)m"
        case 3600..<86400: return "\(seconds / 3600)h \(seconds / 60 % 60)m"
        default: return "\(seconds / 86400)d"
        }
    }
}

enum TransferFilter: String, CaseIterable {
    case all = "All"
    case downloading = "Downloading"
    case seeding = "Seeding"
    case paused = "Paused"

    func includes(_ item: Transfer) -> Bool {
        switch self {
        case .all: true
        case .downloading: item.status == .downloading || item.status == .starting
        case .seeding: item.status == .seeding
        case .paused: item.status == .paused
        }
    }
}

struct SpeedHistory {
    // At 2 Hz, 121 points span 60 seconds.
    static let count = 121
    private(set) var down: [UInt64] = []
    private(set) var up: [UInt64] = []

    mutating func sample(_ items: [Transfer]) {
        guard !items.isEmpty else {
            self = Self()
            return
        }
        if down.count == Self.count {
            down.removeFirst()
            up.removeFirst()
        }
        down.append(items.reduce(0) { $0 + $1.downBps })
        up.append(items.reduce(0) { $0 + $1.upBps })
    }
}

struct SeedPolicy {
    var manual = Set<String>()

    mutating func toPause(_ items: [Transfer], keep: Bool, busy: Set<String>) -> [Transfer] {
        if keep {
            manual.removeAll()
            return []
        }
        manual.formIntersection(
            items.filter {
                $0.status == .seeding || $0.status == .starting || busy.contains($0.id)
            }.map(\.id))
        return items.filter { $0.status == .seeding && !manual.contains($0.id) && !busy.contains($0.id) }
    }
}

enum Source: Equatable, Sendable {
    case file(String)
    case link(String)

    init?(_ raw: String) {
        let lower = raw.lowercased()
        if lower.hasPrefix("magnet:?") || lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            self = .link(raw)
        } else {
            let url = lower.hasPrefix("file:") ? URL(string: raw) : URL(fileURLWithPath: raw)
            guard let url, url.isFileURL, url.pathExtension.lowercased() == "torrent" else { return nil }
            self = .file(url.path)
        }
    }

    static func clipboard(_ text: String) -> [Source] {
        text.split(whereSeparator: \.isWhitespace).compactMap {
            let input = String($0)
            guard case .link = Source(input),
                input.lowercased().hasPrefix("magnet:?") || input.lowercased().contains(".torrent")
            else { return nil }
            return Source(input)
        }
    }
}
