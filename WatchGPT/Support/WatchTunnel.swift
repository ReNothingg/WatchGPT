import Foundation
import Security
import os

// The system can route URLSession via its companion, ignoring proxyConfigurations.
// Only encrypted records cross the HTTPS relay. Secure Transport is used here
// for its in-memory TLS API, without a socket or any trust exceptions.
private final class TLSBuffer {
    var incoming = Data()
    var outgoing = Data()

    func takeOutput() -> Data {
        defer { outgoing = Data() }
        return outgoing
    }
}

final class WatchTLS {
    private let context: SSLContext
    private let buffer = TLSBuffer()

    init(host: String) throws {
        guard let ctx = SSLCreateContext(nil, .clientSide, .streamType) else { throw URLError(.secureConnectionFailed) }
        context = ctx
        let read: SSLReadFunc = { ref, pointer, size in
            let state = Unmanaged<TLSBuffer>.fromOpaque(ref).takeUnretainedValue()
            let requested = size.pointee
            let n = min(state.incoming.count, requested)
            if n > 0 {
                state.incoming.copyBytes(to: pointer.assumingMemoryBound(to: UInt8.self), count: n)
                state.incoming.removeFirst(n)
            }
            size.pointee = n
            return n == requested ? noErr : errSSLWouldBlock
        }
        let write: SSLWriteFunc = { ref, pointer, size in
            let state = Unmanaged<TLSBuffer>.fromOpaque(ref).takeUnretainedValue()
            state.outgoing.append(pointer.assumingMemoryBound(to: UInt8.self), count: size.pointee)
            return noErr
        }
        guard SSLSetIOFuncs(ctx, read, write) == noErr,
              SSLSetConnection(ctx, Unmanaged.passUnretained(buffer).toOpaque()) == noErr,
              SSLSetPeerDomainName(ctx, host, host.utf8.count) == noErr,
              SSLSetProtocolVersionMin(ctx, .tlsProtocol12) == noErr,
              SSLSetSessionConfig(ctx, kSSLSessionConfig_ATSv1) == noErr else {
            throw URLError(.secureConnectionFailed)
        }
    }

    func handshake(host: String, key: String, session: URLSession) async throws -> String {
        var ticket: String?
        for _ in 0..<12 {
            try Task.checkCancellation()
            let result = SSLHandshake(context)
            if result == noErr, let ticket {
                var trust: SecTrust?
                guard SSLCopyPeerTrust(context, &trust) == noErr, let trust,
                      SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString)) == errSecSuccess,
                      SecTrustEvaluateWithError(trust, nil) else {
                    throw URLError(.serverCertificateUntrusted)
                }
                return ticket
            }
            guard result == errSSLWouldBlock else { throw URLError(.secureConnectionFailed) }
            let req = Self.relayRequest(ticket == nil ? "open" : "step", host: host, key: key,
                                       ticket: ticket, content: buffer.takeOutput())
            let (data, response) = try await session.data(for: req)
            let http = try Self.validate(response)
            guard !data.isEmpty, let next = http.value(forHTTPHeaderField: "X-Watch-Ticket"),
                  next.count == 48, next.allSatisfy(\.isHexDigit) else { throw URLError(.badServerResponse) }
            ticket = next
            buffer.incoming.append(data)
        }
        throw URLError(.secureConnectionFailed)
    }

    static func validate(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if response.statusCode == 403 { throw URLError(.userAuthenticationRequired) }
        guard response.statusCode == 200, response.mimeType == "application/octet-stream" else {
            throw URLError(.cannotConnectToHost)
        }
        return response
    }

    static func relayRequest(_ action: String, host: String, key: String, ticket: String?, content: Data) -> URLRequest {
        var req = URLRequest(url: URL(string: "https://dns.redns.bid:8443/v1/" + action)!)
        req.httpMethod = "POST"
        req.setValue("Basic " + Data("watch:\(key)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.setValue(host, forHTTPHeaderField: "X-Watch-Target")
        req.setValue(ticket, forHTTPHeaderField: "X-Watch-Ticket")
        req.httpBody = content
        req.timeoutInterval = action == "send" ? 180 : 15
        return req
    }

    func seal(_ bytes: Data) throws -> Data {
        var written = 0
        let result = bytes.withUnsafeBytes { SSLWrite(context, $0.baseAddress!, bytes.count, &written) }
        guard result == noErr, written == bytes.count else { throw URLError(.secureConnectionFailed) }
        return buffer.takeOutput()
    }

    func read(_ data: Data, receive: (Data) throws -> Void) throws {
        buffer.incoming.append(data)
        var block = [UInt8](repeating: 0, count: 16384)
        while true {
            var n = 0
            let result = SSLRead(context, &block, 16384, &n)
            if n > 0 { try receive(Data(block.prefix(n))) }
            if result == errSSLWouldBlock || result == errSSLClosedGraceful { return }
            guard result == noErr && n > 0 else { throw URLError(.secureConnectionFailed) }
        }
    }
}

// The outer session never receives an OpenAI header, token or plaintext body.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class WatchTunnel {
    private static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 3600
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private var input: URLSession.AsyncBytes.Iterator
    private let task: URLSessionTask
    private let tls: WatchTLS
    private var pending = Data()
    private var length: Int?
    private var chunked = false
    private var remaining = 0
    private var needsCRLF = false
    private var ended = false
    private static let crlf = Data([13, 10])

    private init(input: URLSession.AsyncBytes, tls: WatchTLS) {
        self.input = input.makeAsyncIterator()
        self.task = input.task
        self.tls = tls
    }

    deinit { task.cancel() }

    static func open(_ request: URLRequest, key: String) async throws -> (WatchTunnel, HTTPURLResponse) {
        guard let url = request.url, let host = url.host, AppNetwork.destinations.contains(host),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              url.scheme == "https", url.port == nil || url.port == 443,
              let method = request.httpMethod, ["GET", "POST"].contains(method) else { throw URLError(.badURL) }
        let path = (parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath)
            + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
        var header = "\(method) \(path) HTTP/1.1\r\nHost: \(host)\r\nConnection: close\r\nAccept-Encoding: identity\r\n"
        for (name, value) in request.allHTTPHeaderFields ?? [:] {
            if ["host", "content-length", "connection", "transfer-encoding", "accept-encoding", "proxy-authorization"].contains(name.lowercased()) { continue }
            guard !name.contains(":"), !(name + value).contains(where: { $0.isNewline }) else { throw URLError(.badURL) }
            header += "\(name): \(value)\r\n"
        }
        let body = request.httpBody ?? Data()
        if method == "POST" { header += "Content-Length: \(body.count)\r\n" }
        var message = Data((header + "\r\n").utf8)
        message.append(body)

        let tls = try WatchTLS(host: host)
        let ticket = try await tls.handshake(host: host, key: key, session: transport)
        try Task.checkCancellation()
        var relay = WatchTLS.relayRequest("send", host: host, key: key, ticket: ticket, content: try tls.seal(message))
        relay.timeoutInterval = request.timeoutInterval
        let (bytes, response) = try await transport.bytes(for: relay)
        _ = try WatchTLS.validate(response)
        let stream = WatchTunnel(input: bytes, tls: tls)
        let reply = try await stream.response(url)
        return (stream, reply)
    }

    // Feed complete TLS records to the system library. An outer EOF does not
    // imply that the authenticated inner HTTP response has finished.
    private func receive() async throws {
        try Task.checkCancellation()
        var record = Data()
        for _ in 0..<5 {
            guard let byte = try await input.next() else { throw URLError(.networkConnectionLost) }
            record.append(byte)
        }
        let size = Int(record[3]) * 256 + Int(record[4])
        guard size <= 18432 else { throw URLError(.badServerResponse) }
        record.reserveCapacity(size + 5)
        for _ in 0..<size {
            guard let byte = try await input.next() else { throw URLError(.networkConnectionLost) }
            record.append(byte)
        }
        try tls.read(record) { pending.append($0) }
    }

    private func line() async throws -> String {
        while pending.count <= 65536 {
            if let range = pending.range(of: Self.crlf) {
                let text = String(decoding: pending[..<range.lowerBound], as: UTF8.self)
                pending.removeSubrange(..<range.upperBound)
                return text
            }
            try await receive()
        }
        throw URLError(.badServerResponse)
    }

    private func response(_ url: URL) async throws -> HTTPURLResponse {
        let statusLine = try await line().split(separator: " ")
        guard statusLine.count >= 2, statusLine[0] == "HTTP/1.1", let code = Int(statusLine[1]) else {
            throw URLError(.badServerResponse)
        }
        var fields = [String:String]()
        var total = 0
        while true {
            let item = try await line()
            if item.isEmpty { break }
            total += item.utf8.count
            guard total < 65536, let colon = item.firstIndex(of: ":") else { throw URLError(.badServerResponse) }
            let name = item[..<colon].lowercased()
            let value = item[item.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            fields[name] = value
        }
        guard let http = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: fields)
        else { throw URLError(.badServerResponse) }
        if code == 204 || code == 304 { length = 0 }
        else if fields["transfer-encoding"]?.lowercased() == "chunked" { chunked = true }
        else if let size = Int(fields["content-length"] ?? ""), size >= 0 { length = size }
        else { throw URLError(.badServerResponse) }
        return http
    }

    func nextChunk() async throws -> Data? {
        if ended || length == 0 { return nil }
        if chunked, remaining == 0 {
            if needsCRLF, try await !line().isEmpty { throw URLError(.badServerResponse) }
            let sizeLine = try await line()
            guard let raw = sizeLine.split(separator: ";").first, let size = Int(raw, radix: 16),
                  size >= 0 else { throw URLError(.badServerResponse) }
            if size == 0 { ended = true; return nil }
            remaining = size
            needsCRLF = true
        }
        while pending.isEmpty { try await receive() }
        let size = min(pending.count, length ?? remaining)
        let data = pending.prefix(size)
        pending.removeFirst(size)
        if chunked { remaining -= size } else { length! -= size }
        return data
    }
}

struct WatchBytes: AsyncSequence {
    typealias Element = UInt8
    let direct: URLSession.AsyncBytes?
    let tunnel: WatchTunnel?

    struct Iterator: AsyncIteratorProtocol {
        var direct: URLSession.AsyncBytes.Iterator?
        let tunnel: WatchTunnel?
        var block = Data().makeIterator()

        mutating func next() async throws -> UInt8? {
            guard let tunnel else { return try await direct?.next() }
            if let byte = block.next() { return byte }
            guard let data = try await tunnel.nextChunk() else { return nil }
            block = data.makeIterator()
            return block.next()
        }
    }

    func makeAsyncIterator() -> Iterator {
        Iterator(direct: direct?.makeAsyncIterator(), tunnel: tunnel)
    }
}
