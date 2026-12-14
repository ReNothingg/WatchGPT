import Foundation
import Network
import Observation
import os

// Rotate both connection pools when the route changes. Already running requests
// (including a streamed answer) may finish on the previous connection.
enum AppNetwork {
    private struct Sessions {
        let regular = URLSession(configuration: .default)
        let stream: URLSession = {
            let config = URLSessionConfiguration.default
            config.waitsForConnectivity = true
            config.timeoutIntervalForResource = 3600
            return URLSession(configuration: config)
        }()
    }

    private static let sessions = OSAllocatedUnfairLock(initialState: Sessions())
    static var regular: URLSession { sessions.withLock { $0.regular } }
    static var stream: URLSession { sessions.withLock { $0.stream } }

    static func configure(resolver: URL?) {
        let context = NWParameters.PrivacyContext.default
        // watchOS may prefer an encrypted system resolver or Private Relay.
        let config = resolver.map { url -> NWParameters.PrivacyContext.ResolverConfiguration in
            // Bootstrap this server without asking the hotspot to resolve its name.
            // HTTPS still validates the hostname in the original DoH URL.
            let addresses: [NWEndpoint] = url.host == "dns.redns.bid"
                ? [.hostPort(host: "138.124.127.80", port: 443)] : []
            return .https(url, serverAddresses: addresses)
        }
        context.requireEncryptedNameResolution(config != nil, fallbackResolver: config)
        context.flushCache()
        let old = sessions.withLock { current in
            let previous = current
            current = Sessions()
            return previous
        }
        old.regular.finishTasksAndInvalidate()
        old.stream.finishTasksAndInvalidate()
    }
}

@Observable @MainActor
final class ReDNS {
    static let shared = ReDNS()
    private static let account = "redns.endpoint"
    private static let preference = "redns.enabled"
    private var endpoint: URL?
    private(set) var enabled: Bool
    var configured: Bool { endpoint != nil }

    private init() {
        let imported = Self.importEndpoint()
        endpoint = imported
        enabled = imported != nil && (UserDefaults.standard.object(forKey: Self.preference) as? Bool ?? true)
        if enabled { AppNetwork.configure(resolver: endpoint) }
    }

    func setEnabled(_ value: Bool) {
        guard configured, value != enabled else { return }
        AppNetwork.configure(resolver: value ? endpoint : nil)
        enabled = value
        UserDefaults.standard.set(value, forKey: Self.preference)
    }

    func removeConfiguration() {
        setEnabled(false)
        endpoint = nil
        Keychain.delete(account: Self.account)
        UserDefaults.standard.removeObject(forKey: Self.preference)
        try? FileManager.default.removeItem(at: Self.importFile)
    }

    private static let importFile = FileManager.default.temporaryDirectory.appendingPathComponent("redns.url")

    // Install the private URL separately from the signed product. Delete the
    // staging file only after verifying the Keychain write on the watch.
    private static func importEndpoint() -> URL? {
        let file = importFile
        if let text = try? String(contentsOf: file, encoding: .utf8),
           let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
           url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
           url.query == nil, url.fragment == nil, url.pathComponents.count == 3,
           url.pathComponents[1] == "dns-query" {
            Keychain.save(url, account: account)
            if Keychain.load(URL.self, account: account) == url {
                try? FileManager.default.removeItem(at: file)
            }
        }
        return Keychain.load(URL.self, account: account)
    }

    // Same nonce protocol as ReDNS setup.js. No secret in the probe hostname.
    func check() async throws -> Bool {
        guard let host = endpoint?.host, enabled else { return false }
        let nonce = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        guard let pixel = URL(string: "https://p-\(nonce).\(host)/api/pixel"),
              let probe = URL(string: "https://\(host)/api/probe?n=\(nonce)") else { throw URLError(.badURL) }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        // The resolver can see the nonce even if fetching the pixel fails.
        _ = try? await session.data(for: URLRequest(url: pixel, timeoutInterval: 6))
        try Task.checkCancellation()
        let (data, _) = try await session.data(for: URLRequest(url: probe, timeoutInterval: 6))
        struct Result: Decodable { let seen: Bool; let proto: String }
        let result = try JSONDecoder().decode(Result.self, from: data)
        return result.seen && result.proto == "doh"
    }
}
