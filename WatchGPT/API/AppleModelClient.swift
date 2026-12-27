import CoreGraphics
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum AppleModel {
    static let option = ModelOption(
        slug: "apple-private-cloud-compute",
        displayName: "Apple Intelligence",
        summary: String(localized: "Private Cloud Compute, без поиска, дневной лимит Apple"),
        efforts: ["none", "low", "medium", "high"],
        defaultEffort: "low",
        supportsVerbosity: false,
        priority: 1
    )

    private static let isEntitled = (Bundle.main.object(forInfoDictionaryKey: "ApplePCCEnabled") as? String) == "YES"

    static var isAvailable: Bool {
        guard isEntitled else { return false }
        #if canImport(FoundationModels)
        if #available(watchOS 27.0, *) { return PrivateCloudComputeLanguageModel().isAvailable }
        #endif
        return false
    }
}

struct AppleModelClient: Sendable {
    enum APIError: LocalizedError {
        case unavailable
        case quota(resetAt: Date?)
        case busy
        case tooLong
        case refusal
        case language

        var errorDescription: String? {
            switch self {
            case .unavailable: return String(localized: "Модель Apple сейчас недоступна. Выберите другую модель.")
            case let .quota(resetAt):
                if let resetAt {
                    return String(localized: "Лимит модели Apple исчерпан. Сброс \(resetAt.formatted(.relative(presentation: .named))).")
                }
                return String(localized: "Дневной лимит модели Apple исчерпан.")
            case .busy: return String(localized: "Модель Apple перегружена. Попробуйте чуть позже.")
            case .tooLong: return String(localized: "Чат слишком длинный для модели Apple. Начните новый чат.")
            case .refusal: return String(localized: "Модель Apple отказалась отвечать на этот вопрос.")
            case .language: return String(localized: "Модель Apple не поддерживает этот язык.")
            }
        }
    }

    struct Options: Sendable {
        var effort: String?
        var instructions: String
        var context: String
    }

    func stream(messages: [ChatMessage], options: Options) -> AsyncThrowingStream<ChatGPTClient.StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard AppleModel.isAvailable else { throw APIError.unavailable }
                    #if canImport(FoundationModels)
                    guard #available(watchOS 27.0, *) else { throw APIError.unavailable }
                    try await run(messages: messages, options: options, continuation: continuation)
                    continuation.finish()
                    #else
                    throw APIError.unavailable
                    #endif
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

#if canImport(FoundationModels)
@available(watchOS 27.0, *)
extension AppleModelClient {
    private static let historyShare = 0.5
    private static let charactersPerToken = 2.5

    private func run(
        messages: [ChatMessage],
        options: Options,
        continuation: AsyncThrowingStream<ChatGPTClient.StreamEvent, Error>.Continuation
    ) async throws {
        let model = PrivateCloudComputeLanguageModel()
        if model.quotaUsage.isLimitReached { throw APIError.quota(resetAt: model.quotaUsage.resetDate) }

        let usable = messages.filter { !$0.isError && !$0.text.isEmpty }
        guard let question = usable.last, question.role == .user else { throw APIError.unavailable }

        do {
            let budget = Int(Double(try await model.contextSize) * Self.historyShare * Self.charactersPerToken)
            let session = LanguageModelSession(
                model: model,
                transcript: Self.transcript(Array(usable.dropLast()), instructions: options.instructions, budget: budget)
            )
            let images = model.capabilities.contains(.vision) ? (question.images ?? []).compactMap {
                Attachments.thumbnail($0, maxPixels: Attachments.maxPixels)
            } : []
            let prompt = Prompt {
                "<context>\(options.context)</context>"
                images.map { Attachment($0) }
                question.modelText
            }
            let context = ContextOptions(reasoningLevel: model.capabilities.contains(.reasoning) ? Self.level(options.effort) : nil)
            continuation.yield(.responseStarted)
            var shown = ""
            for try await snapshot in session.streamResponse(to: prompt, contextOptions: context) {
                try Task.checkCancellation()
                let text = snapshot.content
                guard text.count > shown.count, text.hasPrefix(shown) else { continue }
                continuation.yield(.textDelta(String(text.dropFirst(shown.count))))
                shown = text
            }
            continuation.yield(.completed)
        } catch {
            throw Self.translated(error)
        }
    }

    private static func transcript(_ history: [ChatMessage], instructions: String, budget: Int) -> Transcript {
        var kept: [ChatMessage] = []
        var used = 0
        for message in history.reversed() {
            used += message.modelText.count
            guard used <= budget else { break }
            kept.insert(message, at: 0)
        }
        kept = Array(kept.drop { $0.role == .assistant })
        var entries: [Transcript.Entry] = [
            .instructions(.init(segments: [.text(.init(content: instructions))], toolDefinitions: [])),
        ]
        for message in kept {
            let segments: [Transcript.Segment] = [.text(.init(content: message.modelText))]
            entries.append(message.role == .user ? .prompt(.init(segments: segments)) : .response(.init(assetIDs: [], segments: segments)))
        }
        return Transcript(entries: entries)
    }

    private static func level(_ effort: String?) -> ContextOptions.ReasoningLevel? {
        switch effort {
        case "low": return .light
        case "medium": return .moderate
        case "high": return .deep
        default: return nil
        }
    }

    private static func translated(_ error: Error) -> Error {
        if let error = error as? PrivateCloudComputeLanguageModel.Error {
            switch error {
            case .networkFailure: return URLError(.networkConnectionLost)
            case let .quotaLimitReached(details): return APIError.quota(resetAt: details.resetDate)
            case .serviceUnavailable: return APIError.busy
            @unknown default: return error
            }
        }
        if let error = error as? LanguageModelError {
            switch error {
            case .contextSizeExceeded: return APIError.tooLong
            case let .rateLimited(details): return APIError.quota(resetAt: details.resetDate)
            case .guardrailViolation, .refusal: return APIError.refusal
            case .unsupportedLanguageOrLocale: return APIError.language
            case .timeout: return URLError(.timedOut)
            default: return error
            }
        }
        return error
    }
}
#endif
