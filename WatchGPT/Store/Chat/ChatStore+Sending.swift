import Foundation
import WatchKit

extension ChatStore {
    func send(_ raw: String, reasoningEffort: String? = nil) {
        didAutoResume = false
        submit(raw, images: canSubmit(raw) ? takePendingImages() : nil, reasoningEffort: reasoningEffort)
    }

    func solvePendingPhotos() {
        let question = String(localized: "Реши фото")
        guard canSubmit(question), let images = takePendingImages() else { return }
        didAutoResume = false
        submit(question, images: images, photoSolution: true)
    }

    func canSubmit(_ raw: String) -> Bool {
        !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isBusy && AIConsent.shared.isGranted(consentService)
    }

    func askFromSiri(_ raw: String) async throws -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw SiriAskError.empty }
        guard AIConsent.shared.isGranted(consentService) else { throw SiriAskError.noConsent }
        guard auth.isSignedIn else { throw SiriAskError.signedOut }
        guard !isBusy, voicePhase == .idle else { throw SiriAskError.busy }

        newChat()
        siriRequest = true
        didAutoResume = true
        defer { siriRequest = false }
        submit(text)
        let task = sendTask
        await task?.value

        guard let reply = messages.last, reply.role == .assistant, !reply.text.isEmpty else {
            throw SiriAskError.failed(String(localized: "Ответ не получен. Попробуйте ещё раз."))
        }
        if reply.isError { throw SiriAskError.failed(reply.text) }
        return reply.text
    }

    func refine(_ kind: ChatMessage.Refinement) {
        guard lastAnswer != nil, messages.last?.isError != true else { return }
        didAutoResume = false
        submit(kind.label, refine: kind)
    }

    var consentService: AIConsent.Service {
        switch provider {
        case .chatgpt: return .openAI
        case .claude: return .anthropic
        case .apple: return .apple
        }
    }

    var canUseApple: Bool { AppleModel.isAvailable && AIConsent.shared.isGranted(.apple) }

    func retryWithApple() {
        guard !isBusy, canUseApple else { return }
        provider = .apple
        retry()
    }

    var canRefine: Bool {
        !isBusy && messages.last.map { $0.role == .assistant && !$0.isError && !$0.text.isEmpty && $0.text != Self.reportedPlaceholder } == true
    }

    func submit(_ raw: String, refine: ChatMessage.Refinement? = nil, versions: [[ChatMessage]]? = nil, versionIndex: Int? = nil, images: [String]? = nil, photoSolution: Bool? = nil, reasoningEffort: String? = nil) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSubmit(text) else { return }
        speaker.stop()
        interruptedInBackground = isInBackground
        resumeOnActive = false
        lastStreamActivity = .now

        var question = ChatMessage(role: .user, text: text, refine: refine)
        question.versions = versions
        question.versionIndex = versionIndex
        question.images = images
        question.photoSolution = photoSolution
        let reply = ChatMessage(role: .assistant, text: "", claude: provider == .claude ? true : nil, apple: provider == .apple ? true : nil, photoSolution: photoSolution)
        messages.append(question)
        messages.append(reply)
        widgetPending = WidgetPending(
            question: Self.widgetText((images == nil ? "" : "📷 ") + (refine?.label ?? text), limit: 80),
            preview: nil,
            startedAt: .now,
            chatID: conversationID
        )
        publishWidget()
        scrollTarget = reply.id
        status = .sending
        defaults.set(conversationID, forKey: Keys.resumableChatID)
        WKInterfaceDevice.current().play(.start)
        if answerNotifications, !siriRequest { AnswerNotifier.prepare() }

        sendTask = Task { [weak self] in
            await self?.generate(replyID: reply.id, reasoningEffort: reasoningEffort)
        }
    }

    func retry() {
        didAutoResume = false
        resend()
    }

    func resend() {
        guard !isBusy, let lastUser = messages.lastIndex(where: { $0.role == .user }) else { return }
        let question = messages[lastUser]
        guard canSubmit(question.text) else { return }
        messages.removeSubrange(lastUser...)
        submit(question.text, refine: question.refine, versions: question.versions, versionIndex: question.versionIndex, images: question.images, photoSolution: question.photoSolution)
    }

    func stop() {
        resumeOnActive = false
        defaults.removeObject(forKey: Keys.resumableChatID)
        sendTask?.cancel()
        sendTask = nil
    }

    func sceneEnteredBackground() {
        isInBackground = true
        flushChats()
        if isBusy { interruptedInBackground = true }
    }

    func sceneBecameActive() {
        isInBackground = false
        updateKeepAlive()
        if isBusy {
            guard interruptedInBackground, !didAutoResume,
                  Date.now.timeIntervalSince(lastStreamActivity) > 15 else { return }
            resumeOnActive = true
            sendTask?.cancel()
        } else {
            resumePendingIfNeeded()
        }
    }

    func resumeInterrupted() {
        resumeOnActive = false
        interruptedInBackground = false
        guard !didAutoResume, !isInBackground else { return }
        didAutoResume = true
        resend()
    }

    func updateKeepAlive() {
        let working = status != .idle || voicePhase == .recording || voicePhase == .transcribing
        if working {
            keepAlive.hold()
        } else {
            let looking = WKApplication.shared().applicationState == .active
            keepAlive.release(after: looking ? .seconds(2) : .seconds(120))
        }
    }

    static func isTransient(_ error: Error) -> Bool {
        if let urlError = error as? URLError { return urlError.code != .cancelled }
        return (error as NSError).domain == NSPOSIXErrorDomain
    }
}
