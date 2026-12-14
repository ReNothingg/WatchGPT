#if DEBUG
import CryptoKit
#endif
import Foundation
import Observation

@MainActor
@Observable
final class AuthService {
    enum Phase: Equatable {
        case signedOut
        case requestingCode
        case waiting(OAuth.DeviceCode)
        case failed(String)
        case signedIn
    }

    enum AuthError: LocalizedError {
        case signedOut
        var errorDescription: String? { String(localized: "Сессия ChatGPT истекла. Подключите аккаунт заново.") }
    }

    private static let keychainAccount = "chatgpt.tokens"
    private static let apiKeyAccount = "openai.apikey"

    struct StoredAPIKey: Codable, Equatable {
        var key: String
        var isManual: Bool
    }

    private static let claudeKeyAccount = "anthropic.apikey"

    private(set) var phase: Phase
    private(set) var tokens: AuthTokens?
    private(set) var apiKey: StoredAPIKey?
    private(set) var apiKeyError: String?
    private(set) var keyCheck: KeyCheck = .unknown
    private(set) var claudeKey: StoredAPIKey?
    private(set) var claudeKeyCheck: KeyCheck = .unknown

    var hasClaudeKey: Bool { claudeKey != nil }

    enum KeyCheck: Equatable {
        case unknown
        case checking
        case valid
        case invalid(String)
    }

    private var pairingTask: Task<Void, Never>?
    private var refreshTask: Task<AuthTokens, Error>?

    var isSignedIn: Bool { tokens != nil }

    init() {
        let stored = Keychain.load(AuthTokens.self, account: Self.keychainAccount)
        tokens = stored
        phase = stored == nil ? .signedOut : .signedIn
        apiKey = Keychain.load(StoredAPIKey.self, account: Self.apiKeyAccount)
        claudeKey = Keychain.load(StoredAPIKey.self, account: Self.claudeKeyAccount)
        #if DEBUG
        applyBuildKeys()
        #endif
    }

    #if DEBUG
    private func applyBuildKeys() {
        if let key = Self.buildKey("OpenAIAPIKey", prefix: "sk-", marker: "apikey.bundledFingerprint") {
            setAPIKey(StoredAPIKey(key: key, isManual: true))
            apiKeyError = nil
            Task { await self.verifyAPIKey() }
        }
        if let key = Self.buildKey("AnthropicAPIKey", prefix: "sk-ant-", marker: "claudekey.bundledFingerprint") {
            setClaudeKey(StoredAPIKey(key: key, isManual: true))
            Task { await self.verifyClaudeKey() }
        }
    }

    private static func buildKey(_ infoKey: String, prefix: String, marker: String) -> String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: infoKey) as? String else { return nil }
        let key = raw.filter { !$0.isWhitespace && $0 != "\"" }
        guard key.hasPrefix(prefix) else { return nil }
        let fingerprint = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: marker) != fingerprint else { return nil }
        defaults.set(fingerprint, forKey: marker)
        return key
    }
    #endif

    func setManualClaudeKey(_ raw: String) {
        let key = raw.filter { !$0.isWhitespace && $0 != "\"" && $0 != "'" }
        guard !key.isEmpty else { return }
        setClaudeKey(StoredAPIKey(key: key, isManual: true))
        Task { await verifyClaudeKey() }
    }

    func clearClaudeKey() {
        claudeKey = nil
        claudeKeyCheck = .unknown
        Keychain.delete(account: Self.claudeKeyAccount)
    }

    func verifyClaudeKey() async {
        guard let key = claudeKey?.key else {
            claudeKeyCheck = .unknown
            return
        }
        claudeKeyCheck = .checking
        do {
            _ = try await AnthropicClient(apiKey: key).fetchModels()
            guard claudeKey?.key == key else { return }
            claudeKeyCheck = .valid
        } catch {
            guard claudeKey?.key == key else { return }
            claudeKeyCheck = .invalid(error.localizedDescription)
            DiagnosticsLog.shared.record(.answer, message: String(localized: "Ключ Anthropic не прошёл проверку"), detail: error.localizedDescription)
        }
    }

    private func setClaudeKey(_ value: StoredAPIKey) {
        claudeKey = value
        claudeKeyCheck = .unknown
        Keychain.save(value, account: Self.claudeKeyAccount)
    }

    func ensureAPIKey() async throws -> String {
        if let apiKey { return apiKey.key }
        return try await obtainAPIKey()
    }

    @discardableResult
    func obtainAPIKey() async throws -> String {
        let current = try await validTokens()
        do {
            let key = try await OAuth.obtainAPIKey(idToken: current.idToken)
            setAPIKey(StoredAPIKey(key: key, isManual: false))
            apiKeyError = nil
            Task { await verifyAPIKey() }
            return key
        } catch OAuth.Failure.noAPIOrganization {
            apiKeyError = OAuth.Failure.noAPIOrganization.errorDescription
            DiagnosticsLog.shared.record(.voice, message: String(localized: "API-ключ не выдан: нет API-организации во входе ChatGPT"), detail: "organization_id")
            throw OAuth.Failure.noAPIOrganization
        } catch {
            apiKeyError = String(localized: "Не удалось получить API-ключ автоматически: \(error.localizedDescription)")
            DiagnosticsLog.shared.record(.voice, error)
            throw error
        }
    }

    func setManualAPIKey(_ raw: String) {
        let key = raw.filter { !$0.isWhitespace && $0 != "\"" && $0 != "'" }
        guard !key.isEmpty else { return }
        setAPIKey(StoredAPIKey(key: key, isManual: true))
        apiKeyError = nil
        Task { await verifyAPIKey() }
    }

    func clearAPIKey() {
        apiKey = nil
        keyCheck = .unknown
        Keychain.delete(account: Self.apiKeyAccount)
    }

    func verifyAPIKey() async {
        guard let key = apiKey?.key else {
            keyCheck = .unknown
            return
        }
        keyCheck = .checking
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/models/gpt-transcribe")!)
        request.timeoutInterval = 20
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await AppNetwork.regular.data(for: request)
            guard apiKey?.key == key else { return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(status) {
                keyCheck = .valid
                return
            }
            let message = String(OAuth.readableMessage(String(decoding: data, as: UTF8.self)).prefix(140))
            switch status {
            case 401: keyCheck = .invalid(String(localized: "Ключ не подходит. \(message)"))
            case 403, 404: keyCheck = .invalid(String(localized: "Нет доступа к gpt-transcribe в этом проекте. \(message)"))
            default: keyCheck = .invalid(String(localized: "Ошибка проверки (\(status)). \(message)"))
            }
            DiagnosticsLog.shared.record(.voice, message: String(localized: "API-ключ не прошёл проверку"), detail: "HTTP \(status)")
        } catch {
            guard apiKey?.key == key else { return }
            keyCheck = .invalid(String(localized: "Не удалось проверить: \(error.localizedDescription)"))
        }
    }

    private func setAPIKey(_ value: StoredAPIKey) {
        apiKey = value
        Keychain.save(value, account: Self.apiKeyAccount)
    }

    func startPairing() {
        pairingTask?.cancel()
        phase = .requestingCode
        pairingTask = Task { [weak self] in
            do {
                let code = try await OAuth.requestDeviceCode()
                self?.phase = .waiting(code)
                let tokens = try await OAuth.waitForApproval(code)
                self?.store(tokens)
                self?.phase = .signedIn
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                self?.phase = .failed(error.localizedDescription)
            }
        }
    }

    func signOut() {
        pairingTask?.cancel()
        refreshTask?.cancel()
        refreshTask = nil
        tokens = nil
        Keychain.delete(account: Self.keychainAccount)
        if apiKey?.isManual == false { clearAPIKey() }
        phase = .signedOut
    }

    func validTokens() async throws -> AuthTokens {
        guard let current = tokens else { throw AuthError.signedOut }
        if current.needsRefresh { return try await refresh() }
        return current
    }

    @discardableResult
    func refresh() async throws -> AuthTokens {
        if let refreshTask { return try await refreshTask.value }
        guard let current = tokens else { throw AuthError.signedOut }

        let task = Task<AuthTokens, Error> {
            do {
                return try await OAuth.refresh(current)
            } catch OAuth.RefreshFailure.permanent {
                throw AuthError.signedOut
            } catch OAuth.RefreshFailure.transient(let error) {
                throw error
            }
        }
        refreshTask = task
        defer { refreshTask = nil }

        let updated: AuthTokens
        do {
            updated = try await task.value
        } catch AuthError.signedOut {
            signOut()
            throw AuthError.signedOut
        }
        guard tokens?.refreshToken == current.refreshToken else { throw AuthError.signedOut }
        store(updated)
        return updated
    }

    private func store(_ tokens: AuthTokens) {
        self.tokens = tokens
        Keychain.save(tokens, account: Self.keychainAccount)
    }
}
