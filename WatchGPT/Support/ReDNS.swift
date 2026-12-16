import Foundation
import Network
import Observation
import os

// Keep default networking for other services. An HTTPS proxy performs a keyed
// DoH lookup on the ReDNS host and forwards the original OpenAI TLS stream.
enum AppNetwork {
    static let gateway = "dns.redns.bid"
    static let destinations = ["auth.openai.com", "chatgpt.com", "api.openai.com"]

    private struct Sessions {
        let regular: URLSession
        let stream: URLSession

        init(resolver: URL? = nil) {
            let config = URLSessionConfiguration.default
            if let resolver, resolver.host == gateway {
                let tls = NWProtocolTLS.Options()
                sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, gateway)
                var proxy = ProxyConfiguration(
                    httpCONNECTProxy: .hostPort(host: NWEndpoint.Host(gateway), port: 8443),
                    tlsOptions: tls
                )
                proxy.matchDomains = destinations
                proxy.allowFailover = false
                proxy.applyCredential(username: "watch", password: resolver.lastPathComponent)
                config.proxyConfigurations = [proxy]
            }
            regular = URLSession(configuration: config)
            config.waitsForConnectivity = true
            config.timeoutIntervalForResource = 3600
            stream = URLSession(configuration: config)
        }
    }

    private static let sessions = OSAllocatedUnfairLock(initialState: Sessions())
    static var regular: URLSession { sessions.withLock { $0.regular } }
    static var stream: URLSession { sessions.withLock { $0.stream } }

    static func configure(resolver: URL?) {
        let next = Sessions(resolver: resolver)
        let old = sessions.withLock { current in
            let previous = current
            current = next
            return previous
        }
        // In-flight answers can finish, new requests use the new route.
        old.regular.finishTasksAndInvalidate()
        old.stream.finishTasksAndInvalidate()
    }
}

private final class RouteMetrics: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let usedProxy = OSAllocatedUnfairLock(initialState: false)
    var confirmed: Bool { usedProxy.withLock { $0 } }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let transactions = metrics.transactionMetrics
        let proxied = !transactions.isEmpty && transactions.allSatisfy(\.isProxyConnection)
        usedProxy.withLock { $0 = proxied }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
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
                try? FileManager.default.removeItem(at: file)
            }
        }
        guard let url = Keychain.load(URL.self, account: account), url.host == AppNetwork.gateway else { return nil }
        return url
    }

    enum CheckError: Error { case disabled, denied, unavailable, unverified }

    // Use public resources without the user's OAuth token or an extra pairing code.
    func check() async throws {
        guard configured, enabled else { throw CheckError.disabled }
        let session = AppNetwork.regular
        for address in ["https://auth.openai.com/.well-known/openid-configuration", "https://chatgpt.com/backend-api/me"] {
            let metrics = RouteMetrics()
            var request = URLRequest(url: URL(string: address)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            request.httpShouldHandleCookies = false
            let (data, response) = try await session.data(for: request, delegate: metrics)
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
            guard metrics.confirmed else { throw CheckError.unverified }
        }
    }
}
