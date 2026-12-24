import CTide
import Foundation

// All librqbit calls share a thread-safe session. The handle never leaves this owner.
final class Engine: @unchecked Sendable {
    private let handle: OpaquePointer

    private struct Config: Encodable {
        let downloadDir: String
        let downloadLimit, uploadLimit: UInt32?
        let acceptIncoming: Bool
        let port: UInt16
        let isolatedRoot: String?
    }

    private struct Command: Encodable {
        let action: String
        var source: String?
        var folder: String?
        var remote: Bool?
        var id: String?
        var delete: Bool?
    }

    init(_ settings: Settings, isolatedRoot: URL? = nil) throws {
        let config = Config(
            downloadDir: settings.downloadDir, downloadLimit: settings.downloadLimit,
            uploadLimit: settings.uploadLimit, acceptIncoming: settings.acceptIncoming,
            port: settings.port, isolatedRoot: isolatedRoot?.path)
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let json = String(decoding: try encoder.encode(config), as: UTF8.self)
        var error: UnsafeMutablePointer<CChar>?
        guard let engine = tide_open(json, &error) else {
            guard let error else { throw TideError("Unable to start BitTorrent.") }
            defer { tide_free(error) }
            throw TideError(String(cString: error))
        }
        handle = engine
    }

    deinit { tide_close(handle) }

    func limits(_ settings: Settings) {
        tide_limits(handle, settings.downloadLimit ?? 0, settings.uploadLimit ?? 0)
    }

    func snapshot() throws -> [Transfer] {
        guard let result = tide_snapshot(handle) else { throw TideError("Unable to read transfers.") }
        defer { tide_free(result) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([Transfer].self, from: Data(bytes: result, count: strlen(result)))
    }

    func add(_ source: Source, folder: String) async throws {
        switch source {
        case .file(let path): try await submit(Command(action: "add", source: path, folder: folder, remote: false))
        case .link(let link): try await submit(Command(action: "add", source: link, folder: folder, remote: true))
        }
    }

    func pause(_ id: String) async throws { try await submit(Command(action: "pause", id: id)) }
    func resume(_ id: String) async throws { try await submit(Command(action: "resume", id: id)) }
    func remove(_ id: String, delete: Bool) async throws {
        try await submit(Command(action: "remove", id: id, delete: delete))
    }

    private final class Completion {
        let continuation: CheckedContinuation<Void, Error>
        init(_ continuation: CheckedContinuation<Void, Error>) { self.continuation = continuation }
    }

    private func submit(_ command: Command) async throws {
        let json = String(decoding: try JSONEncoder().encode(command), as: UTF8.self)
        defer { withExtendedLifetime(self) {} }
        try await withCheckedThrowingContinuation { continuation in
            let context = Unmanaged.passRetained(Completion(continuation)).toOpaque()
            tide_submit(handle, json, context) { context, error in
                let completion = Unmanaged<Completion>.fromOpaque(context).takeRetainedValue()
                if let error {
                    completion.continuation.resume(throwing: TideError(String(cString: error)))
                } else {
                    completion.continuation.resume()
                }
            }
        }
    }
}
