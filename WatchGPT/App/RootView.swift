import AppIntents
import AuthenticationServices
import SwiftUI
import WatchKit

struct RootView: View {
    @Environment(AuthService.self) private var auth
    @Environment(ChatStore.self) private var store
    @State private var consent = AIConsent.shared
    @State private var browserSession: ASWebAuthenticationSession?

    var body: some View {
        Group {
            if !consent.isGranted(.openAI) {
                NavigationStack {
                    ConsentView(service: .openAI) {
                        Task { await start() }
                    }
                }
            } else if auth.isSignedIn {
                NavigationStack(path: Bindable(store).path) {
                    ChatView()
                }
            } else {
                NavigationStack {
                    PairingView()
                }
            }
        }
        .environment(\.openURL, OpenURLAction(handler: openLink))
        .onChange(of: auth.isSignedIn) { _, signedIn in
            if signedIn {
                WKHaptics.success()
                Task { await store.refreshMeta(force: true) }
                Task { if auth.apiKey == nil, store.usesCloudVoice { _ = try? await auth.obtainAPIKey() } }
            } else {
                store.signedOut()
            }
            store.publishWidget()
        }
        .onChange(of: auth.claudeKey) { _, _ in
            store.claudeKeyChanged()
        }
        .task {
            if AskRequest.consume() { store.pendingAsk = true }
            store.publishWidget()
            guard consent.isGranted(.openAI) else { return }
            await start()
        }
    }

    private func openLink(_ url: URL) -> OpenURLAction.Result {
        let scheme = url.scheme?.lowercased()
        guard scheme == "https" || scheme == "http" else { return .systemAction }
        guard browserSession == nil else { return .handled }
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { _, _ in
            Task { @MainActor in browserSession = nil }
        }
        session.prefersEphemeralWebBrowserSession = true
        guard session.start() else { return .systemAction }
        browserSession = session
        return .handled
    }

    private func start() async {
        store.resumePendingIfNeeded()
        Task.detached(priority: .utility) { await SmartPlaceStore.syncRelevanceIfNeeded() }
        if auth.isSignedIn, auth.apiKey == nil, store.usesCloudVoice {
            Task { _ = try? await auth.obtainAPIKey() }
        }
        await store.refreshMeta()
    }
}
