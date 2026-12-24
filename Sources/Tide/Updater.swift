import AppKit

enum Updater {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    #if arch(arm64)
        static let arch = "arm64"
    #else
        static let arch = "x64"
    #endif

    static var installed: URL? {
        let url = Bundle.main.bundleURL.resolvingSymlinksInPath()
        guard url.pathExtension == "app", Bundle.main.bundleIdentifier == "dev.tide.app",
            !url.path.hasPrefix("/Volumes/"), !url.path.contains("/AppTranslocation/")
        else { return nil }
        return url
    }

    struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browserDownloadUrl: URL
            let size: Int64?
        }
        let tagName: String
        let assets: [Asset]

        func update(from current: String) throws -> (version: String, url: URL, size: Int64?)? {
            let latest = tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName
            func numbers(_ version: String) throws -> [UInt] {
                let parts = version.split(separator: ".", omittingEmptySubsequences: false)
                let values = parts.compactMap { UInt($0) }
                guard parts.count == 3, values.count == 3, values.map(String.init).joined(separator: ".") == version
                else { throw TideError("Invalid release version.") }
                return values
            }
            guard try numbers(current).lexicographicallyPrecedes(numbers(latest)) else { return nil }
            let name = "Tide-\(latest)-\(arch).zip"
            guard let asset = assets.first(where: { $0.name == name }),
                asset.browserDownloadUrl.scheme == "https", asset.browserDownloadUrl.host == "github.com"
            else {
                throw TideError("The release is missing \(name).")
            }
            return (latest, asset.browserDownloadUrl, asset.size)
        }
    }

    enum State {
        case idle, checking, current
        case downloading(version: String, received: Int64, total: Int64?)
        case verifying(String)
        case ready(Prepared)
        case installing
        case installed
        case failed(String)

        var canCheck: Bool {
            switch self {
            case .idle, .current, .failed: true
            default: false
            }
        }

        var showInTransfers: Bool {
            switch self {
            case .downloading, .verifying, .ready, .installing, .installed: true
            default: false
            }
        }
    }

    // Only the explicit install action swaps the running app. Keep the candidate
    // on the same volume so even a failed swap leaves the current app in place.
    final class Prepared: Sendable {
        let version: String
        fileprivate let directory: URL
        private let bundle: URL
        private let originalFileNumber: UInt64
        fileprivate var candidate: URL { directory.appendingPathComponent("Tide.app") }

        fileprivate init(version: String, bundle: URL) throws {
            self.version = version
            self.bundle = bundle
            originalFileNumber = try Self.fileNumber(of: bundle)
            directory = try FileManager.default.url(
                for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: bundle, create: true)
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        private static func fileNumber(of url: URL) throws -> UInt64 {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let number = attributes[.systemFileNumber] as? UInt64 else {
                throw TideError("Couldn’t locate the installed copy of Tide.")
            }
            return number
        }

        fileprivate func verify() throws {
            let requirement =
                #"=identifier "dev.tide.app" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "F7V5WN6QMV""#
            try run(
                "/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R", requirement, candidate.path],
                "The update isn’t signed by Tide’s developer.")
            #if arch(arm64)
                let cpu = CPU_TYPE_ARM64
            #else
                let cpu = CPU_TYPE_X86_64
            #endif
            guard try candidate.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
                let app = Bundle(url: candidate),
                app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version,
                app.executableArchitectures?.contains(NSNumber(value: cpu)) == true
            else { throw TideError("The update doesn’t match this version or Mac.") }
        }

        func install() throws {
            // The download may have been idle for hours. Verify again immediately before swapping.
            try verify()
            guard try Self.fileNumber(of: bundle) == originalFileNumber else {
                throw TideError("Tide changed on disk. Reopen it before updating.")
            }
            guard renamex_np(candidate.path, bundle.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            // Termination can skip deinit. Remove the swapped-out copy now.
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private static func run(_ tool: String, _ arguments: [String], _ failure: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw TideError(failure) }
    }

    static func prepare(zip: URL, version: String, for bundle: URL) throws -> Prepared {
        let prepared = try Prepared(version: version, bundle: bundle)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, prepared.directory.path], "Couldn’t unpack the update.")
        try prepared.verify()
        return prepared
    }

    static func check(
        bundle: URL?, current: String = version,
        progress: @MainActor @Sendable (State) -> Void
    ) async throws -> Prepared? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": "Tide/\(current)"]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let api = URL(string: "https://api.github.com/repos/darasus/tide/releases/latest")!
        let (data, response) = try await session.data(from: api)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw TideError("Couldn’t reach GitHub.") }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(Release.self, from: data)
        guard let update = try release.update(from: current) else { return nil }
        guard let bundle else {
            throw TideError("Tide \(update.version) is available. Open your installed copy of Tide to update.")
        }
        let zip = FileManager.default.temporaryDirectory.appendingPathComponent("Tide-\(UUID()).zip")
        defer { try? FileManager.default.removeItem(at: zip) }
        let delegate = Download(destination: zip)
        let downloadSession = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { downloadSession.invalidateAndCancel() }
        await progress(.downloading(version: update.version, received: 0, total: update.size))
        downloadSession.downloadTask(with: update.url).resume()
        for try await (received, expected) in delegate.events.stream {
            let total = expected > 0 ? expected : update.size
            await progress(.downloading(version: update.version, received: received, total: total))
        }
        try Task.checkCancellation()
        await progress(.verifying(update.version))
        return try prepare(zip: zip, version: update.version, for: bundle)
    }

    private final class Download: NSObject, URLSessionDownloadDelegate {
        let destination: URL
        let events = AsyncThrowingStream<(Int64, Int64), Error>.makeStream(bufferingPolicy: .bufferingNewest(1))

        init(destination: URL) { self.destination = destination }

        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask,
            didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) {
            events.continuation.yield((totalBytesWritten, totalBytesExpectedToWrite))
        }

        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask,
            didFinishDownloadingTo location: URL
        ) {
            do {
                guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw TideError("The update download failed.")
                }
                try FileManager.default.moveItem(at: location, to: destination)
                events.continuation.finish()
            } catch { events.continuation.finish(throwing: error) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error { events.continuation.finish(throwing: error) }
        }
    }

    @MainActor static func restart() throws {
        guard let bundle = installed else { throw TideError("Reopen Tide from Applications.") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open "$2""#,
            "sh", String(getpid()), bundle.path,
        ]
        try process.run()
        NSApp.terminate(nil)
    }
}
