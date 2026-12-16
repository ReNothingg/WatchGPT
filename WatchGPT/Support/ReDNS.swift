import Foundation
import Observation
import os

enum AppNetwork {
    static let gateway = "dns.redns.bid"
    static let destinations = ["auth.openai.com", "chatgpt.com", "api.openai.com"]

    final class Session: Sendable {
        private let direct: URLSession
        private let key: String?
        var tunneled: Bool { key != nil }

        init(key: String?, streaming: Bool) {
            self.key = key
            let config = URLSessionConfiguration.default
            if streaming {
                config.waitsForConnectivity = true
                config.timeoutIntervalForResource = 3600
            }
            direct = URLSession(configuration: config)
        }

        deinit { direct.finishTasksAndInvalidate() }

        private func route(_ request: URLRequest) -> String? {
            guard let host = request.url?.host, destinations.contains(host) else { return nil }
            return key
        }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            guard let key = route(request) else { return try await direct.data(for: request) }
            let (stream, response) = try await WatchTunnel.open(request, key: key)
            var data = Data()
            while let block = try await stream.nextChunk() { data.append(block) }
            return (data, response)
        }

        func upload(for request: URLRequest, from body: Data) async throws -> (Data, URLResponse) {
            guard route(request) != nil else { return try await direct.upload(for: request, from: body) }
            var req = request
            req.httpBody = body
            return try await data(for: req)
        }

        func bytes(for request: URLRequest, delegate: URLSessionTaskDelegate?) async throws -> (WatchBytes, URLResponse) {
            if let key = route(request) {
                let (stream, response) = try await WatchTunnel.open(request, key: key)
                return (WatchBytes(direct: nil, tunnel: stream), response)
            }
            let (bytes, response) = try await direct.bytes(for: request, delegate: delegate)
            return (WatchBytes(direct: bytes, tunnel: nil), response)
        }
    }

    private struct Sessions {
        let regular: Session
        let stream: Session
        init(key: String? = nil) {
            regular = Session(key: key, streaming: false)
            stream = Session(key: key, streaming: true)
        }
    }
    private static let sessions = OSAllocatedUnfairLock(initialState: Sessions())
    static var regular: Session { sessions.withLock { $0.regular } }
    static var stream: Session { sessions.withLock { $0.stream } }

    static func configure(resolver: URL?) {
        let next = Sessions(key: resolver?.lastPathComponent)
        sessions.withLock { $0 = next }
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
           url.scheme == "https", url.host == AppNetwork.gateway, url.port == nil, url.user == nil, url.password == nil,
           url.query == nil, url.fragment == nil, url.pathComponents.count == 3,
           url.pathComponents[1] == "dns-query" {
            Keychain.save(url, account: account)
            if Keychain.load(URL.self, account: account) == url {
                // A manual provisioning file explicitly activates this route once.
                // Launching again without the file preserves the user's toggle.
                UserDefaults.standard.set(true, forKey: preference)
                try? FileManager.default.removeItem(at: file)
            }
        }
        guard let url = Keychain.load(URL.self, account: account), url.host == AppNetwork.gateway else { return nil }
        return url
    }

    enum CheckError: Error { case missingKey, disabled, denied, unavailable, unverified }

    // Use public resources without the user's OAuth token or an extra pairing code.
    func check() async throws {
        guard configured else { throw CheckError.missingKey }
        guard enabled else { throw CheckError.disabled }
        let session = AppNetwork.regular
        guard session.tunneled else { throw CheckError.unverified }
        for address in ["https://auth.openai.com/.well-known/openid-configuration", "https://chatgpt.com/backend-api/me"] {
            var request = URLRequest(url: URL(string: address)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            request.httpShouldHandleCookies = false
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else { throw CheckError.unavailable }
            if http.statusCode == 403 || http.statusCode == 407 { throw CheckError.denied }
            if request.url?.host == "auth.openai.com" {
                guard http.statusCode == 200,
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      obj["issuer"] is String else { throw CheckError.unavailable }
            } else if http.statusCode != 401 {
                throw CheckError.unavailable
            }
        }
    }
}
