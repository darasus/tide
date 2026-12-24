import Foundation
import Security

enum License: Equatable {
    case community
    case trial(until: Date)
    case activated
    case unavailable

    static let site: URL? = {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "TideStore") as? String,
            let url = URL(string: value), url.scheme == "https", url.host != nil else { return nil }
        return url
    }()

    static func trial(file: URL, now: Date) throws -> License {
        let start: Date
        if FileManager.default.fileExists(atPath: file.path) {
            start = try JSONDecoder().decode(Date.self, from: Data(contentsOf: file))
        } else {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(now).write(to: file, options: .withoutOverwriting)
            start = now
        }
        return .trial(until: start.addingTimeInterval(14 * 86400))
    }

    func allowsTransfers(at date: Date = Date()) -> Bool {
        switch self {
        case .activated, .community: true
        case .trial(let until): date < until
        case .unavailable: false
        }
    }

    static func normalized(_ input: String) throws -> String {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard key.wholeMatch(of: /TIDE(-[A-F0-9]{8}){4}/) != nil else {
            throw TideError("Enter the full activation key starting with TIDE-.")
        }
        return key
    }

    struct InvalidKey: LocalizedError {
        var errorDescription: String? { "This key is invalid or has been refunded." }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }

    static func request(_ path: String, key: String) async throws -> Data {
        guard let site else { throw TideError("This is a community build.") }
        var request = URLRequest(url: site.appending(path: "api/\(path)"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["key": key, "arch": Updater.arch])
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 403 where (try? JSONDecoder().decode([String: String].self, from: data))?["error"] == "invalid_key":
            throw InvalidKey()
        default: throw TideError("Couldn’t reach the Tide store. Please try again later.")
        }
    }
}

struct ActivationKey {
    let site: URL
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.tide.app.activation",
         kSecAttrAccount as String: site.absoluteString]
    }

    func read() throws -> String? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw TideError("Unlock your login keychain to access Tide.")
        }
        return try License.normalized(String(decoding: data, as: UTF8.self))
    }

    func remove() { SecItemDelete(query as CFDictionary) }

    func save(_ key: String) throws {
        let data = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = Data(key.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw TideError("Couldn’t save your key in Keychain.") }
    }
}
