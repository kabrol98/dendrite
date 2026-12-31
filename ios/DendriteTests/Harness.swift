import Foundation
@testable import Dendrite

/// In-memory store that can fail on demand.
final class MemoryStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [SecretItem: Data] = [:]
    private var failing: Set<SecretItem> = []
    static let error = Failure(.storage, .storage(-25308))

    func failWrites(_ items: Set<SecretItem>) { lock.withLock { failing = items } }
    func read(_ item: SecretItem) throws -> Data? { lock.withLock { items[item] } }
    func write(_ item: SecretItem, _ data: Data) throws {
        try lock.withLock {
            if failing.contains(item) { throw Self.error }
            items[item] = data
        }
    }
    func delete(_ item: SecretItem) throws { lock.withLock { items[item] = nil } }

    var registration: Registration? { decode(.registration) }
    var credentials: Credentials? { decode(.credentials) }
    private func decode<T: Decodable>(_ item: SecretItem) -> T? { try! read(item).map { try! JSONDecoder().decode(T.self, from: $0) } }
}

/// Stands in for the web sheet only. The callback goes to the real loopback listener.
@MainActor final class FakeBrowser: AuthBrowser {
    enum Action { case decide(MockProvider.Decision), closeSheet, killListenerThenClose, wait }
    var action = Action.decide(.approve)
    var edit: (inout [URLQueryItem]) -> Void = { _ in }
    var killListener: () -> Void = {}
    private(set) var opened: [URL] = []
    private(set) var callbacks: [URL] = []
    private(set) var closeCount = 0
    private let provider: MockProvider

    init(provider: MockProvider) { self.provider = provider }
    var query: [String: String] { Self.query(opened.last!) }
    static func query(_ url: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
    }

    func open(_ url: URL, onEnd: @escaping @MainActor () -> Void) -> Bool {
        opened.append(url)
        switch action {
        case .wait: break
        case .closeSheet: onEnd()
        case .killListenerThenClose: killListener(); onEnd()
        case .decide(let decision):
            var callback = URLComponents(string: provider.callback(for: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!, decision))!
            var items = callback.queryItems!
            edit(&items)
            callback.percentEncodedQuery = Encoding.form(items.map { ($0.name, $0.value ?? "") })
            callbacks.append(callback.url!)
            Task { _ = await LoopbackServer.get(port: UInt16(callback.port!), target: callback.path + "?" + callback.percentEncodedQuery!) }
        }
        return true
    }
    func close() { closeCount += 1 }
}

final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var offset: TimeInterval = 0
    var now: Date { lock.withLock { .now.addingTimeInterval(offset) } }
    func advance(_ seconds: TimeInterval) { lock.withLock { offset += seconds } }
}

@MainActor final class Harness {
    let provider = MockProvider()
    let store: MemoryStore
    let browser: FakeBrowser
    let log = DiagnosticLog()
    let clock = Clock()
    let oauth: OAuthClient
    let vault: TokenVault
    let receiver: CallbackReceiver
    let flow: SignInFlow
    let inference: InferenceClient

    init(store: MemoryStore = MemoryStore()) {
        self.store = store
        provider.streamDelay = .milliseconds(1)
        browser = FakeBrowser(provider: provider)
        let steps = StepLog(log: log, mode: .mock)
        oauth = OAuthClient(config: MockProvider.config, transport: provider, log: steps)
        vault = TokenVault(store: store, oauth: oauth, revokeRetryDelay: .milliseconds(1), now: { [clock] in clock.now })
        receiver = CallbackReceiver(browser: browser, log: steps)
        flow = SignInFlow(oauth: oauth, vault: vault, receiver: receiver, now: { [clock] in clock.now })
        inference = InferenceClient(config: MockProvider.config, transport: provider, vault: vault, log: steps)
        receiver.onListening = { [browser] server in browser.killListener = { server.stop() } }
    }

    func app() -> AppModel {
        AppModel(mode: .mock, backend: .init(
            config: MockProvider.config, transport: provider, store: store, browser: browser, log: StepLog(log: log, mode: .mock)), log: log)
    }

    /// Runs a sign-in and returns the failure, logging it as the app does.
    func failure(askForConsent: Bool = false) async -> Failure.Kind? {
        do { _ = try await flow.signIn(askForConsent: askForConsent); return nil } catch let failure as Failure {
            oauth.log.fail(failure)
            return failure.kind
        } catch { return nil }
    }

    func requests(_ path: String) -> [URLRequest] { provider.requests.filter { $0.url!.path().hasSuffix(path) } }
    func grants(_ type: String) -> [[String: String]] { requests("/oauth/token").map(MockProvider.fields).filter { $0["grant_type"] == type } }
}

@MainActor func kind(_ work: () async throws -> Void) async -> Failure.Kind? {
    do { try await work(); return nil } catch { return (error as? Failure)?.kind }
}
