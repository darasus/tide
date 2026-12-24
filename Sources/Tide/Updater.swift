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
        }
        let tagName: String
        let assets: [Asset]

        func update(from current: String) throws -> (version: String, url: URL)? {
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
            guard let url = assets.first(where: { $0.name == name })?.browserDownloadUrl,
                url.scheme == "https", url.host == "github.com"
            else {
                throw TideError("The release is missing \(name).")
            }
            return (latest, url)
        }
    }

    static func check(bundle: URL) async throws -> String? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": "Tide/\(version)"]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let api = URL(string: "https://api.github.com/repos/darasus/tide/releases/latest")!
        let (data, response) = try await session.data(from: api)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw TideError("Couldn’t reach GitHub.") }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(Release.self, from: data)
        guard let update = try release.update(from: version) else { return nil }
        let (zip, download) = try await session.download(from: update.url)
        guard (download as? HTTPURLResponse)?.statusCode == 200 else { throw TideError("Download failed.") }
        try install(zip: zip, version: update.version, over: bundle)
        return update.version
    }

    static func install(zip: URL, version: String, over bundle: URL) throws {
        let fm = FileManager.default
        let staging = bundle.deletingLastPathComponent().appendingPathComponent(".tide-update-\(UUID())")
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let candidate = staging.appendingPathComponent("Tide.app")
        func run(_ tool: String, _ arguments: [String], _ failure: String) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw TideError(failure) }
        }
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, staging.path], "Couldn’t unpack the update.")
        let requirement =
            #"=identifier "dev.tide.app" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "F7V5WN6QMV""#
        try run(
            "/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R", requirement, candidate.path],
            "The update isn’t signed by Tide’s developer.")
        guard try candidate.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
            Bundle(url: candidate)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version
        else { throw TideError("Unexpected update bundle.") }
        // Both paths are on one volume. A failed atomic swap leaves the current app intact.
        guard renamex_np(candidate.path, bundle.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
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
