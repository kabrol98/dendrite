@_exported import DendriteAppCore
import Foundation

extension AppModel {
    /// The student's ChatGPT account. A Debug build launched with `-demo` uses a fake provider instead.
    static func standard() -> AppModel {
        let log = DiagnosticLog(defaults: .standard)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            let mock = MockProvider()
            mock.gapReplies = UserDefaults.standard.string(forKey: "gap-replies").flatMap(MockProvider.GapReplies.init) ?? .good
            return AppModel(mode: .mock, backend: Backend(
                config: MockProvider.config, transport: mock, store: KeychainStore(service: "dendrite.mock"),
                browser: SystemAuthBrowser(), log: StepLog(log: log, mode: .mock), authorizePage: { try await mock.startPage() }), log: log)
        }
        #endif
        return AppModel(mode: .live, backend: Backend(
            config: .openAI, transport: URLSessionTransport(), store: KeychainStore(service: "dendrite.live"),
            browser: SystemAuthBrowser(), log: StepLog(log: log, mode: .live)), log: log)
    }
}
