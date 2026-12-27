import AppIntents
import SwiftUI
import WatchKit

@main
struct WatchGPTApp: App {
    @WKApplicationDelegateAdaptor(WatchNotificationDelegate.self) private var notificationDelegate
    @State private var auth: AuthService
    @State private var store: ChatStore
    @Environment(\.scenePhase) private var scenePhase

    init() {
        _ = ReDNS.shared
        if CommandLine.arguments.contains("--verify-watch-route") {
            Task {
                let outcome: String
                do {
                    try await ReDNS.shared.check()
                    outcome = "confirmed"
                } catch let error as ReDNS.CheckError {
                    outcome = String(describing: error)
                } catch {
                    outcome = "error " + String((error as NSError).code)
                }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("watch-route.txt")
                try? ("\(Date()) " + outcome).write(to: file, atomically: true, encoding: .utf8)
            }
        }
        let auth = AuthService()
        let store = ChatStore(auth: auth)
        _auth = State(initialValue: auth)
        _store = State(initialValue: store)
        AppDependencyManager.shared.add(dependency: store)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(auth)
                .environment(store)
                .tint(Theme.accent)
                .onOpenURL { store.handle(url: $0) }
                .onReceive(NotificationCenter.default.publisher(for: .watchGPTAskRequested)) { _ in
                    if AskRequest.consume() { store.pendingAsk = true }
                }
        }
        .backgroundTask(.appRefresh(ChatStore.usageRefreshID)) {
            await store.refreshUsageInBackground()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.sceneBecameActive()
                if AskRequest.consume() { store.pendingAsk = true }
                Task { await store.refreshMeta() }
            } else if phase == .background {
                store.sceneEnteredBackground()
                store.publishWidget()
            }
        }
    }
}
