import DendriteCore
import Foundation
import Testing
@testable import Dendrite

/// Waits for something that should happen soon. A slow machine can miss it, so this fails instead of hanging the whole run.
@MainActor func wait(for what: Comment, until isReady: () -> Bool) async throws {
    // In a full run, other tests can hold the main thread for most of two minutes.
    let deadline = ContinuousClock.now + .seconds(300)
    while !isReady(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
    try #require(isReady(), what)
}

/// A loop over cards. A mistake can make one endless, so this fails instead of hanging the whole run.
@MainActor func repeatWhile(
    _ isGoing: () -> Bool, limit: Int = 500, at place: SourceLocation = #_sourceLocation, _ body: () throws -> Void
) throws {
    for _ in 0..<limit {
        guard isGoing() else { return }
        try body()
    }
    try #require(!isGoing(), "still going after \(limit) rounds", sourceLocation: place)
}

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
            Task { _ = await LoopbackServer.get(port: UInt16(callback.port!), target: callback.path + "?" + callback.percentEncodedQuery!, timeout: .seconds(120)) }
        }
        return true
    }
    func close() { closeCount += 1 }
}

/// Lets nobody past until it opens, and ignores cancellation.
@MainActor final class Gate {
    private(set) var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func pass() async { if !isOpen { await withCheckedContinuation { waiting.append($0) } } }
    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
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
        receiver.checkTimeout = .seconds(60)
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

extension AminoAcidDeck {
    /// For tests that count other cards.
    static func empty() throws -> AminoAcidDeck {
        try AminoAcidDeck(
            deck: Data(#"{"schema_version":1,"amino_acids":[],"cards":[],"contrasts":[]}"#.utf8), structures: Data(#"{"schema_version":1,"structures":[]}"#.utf8))
    }
}

extension StudyModel {
    func reason(_ id: String) -> String { cards.card(id).map(reviewReason) ?? "" }
    var upcoming: [ReviewDay] { upcomingReviews(expected: [:]) }
}

/// Today's review as its screen uses it: the plan, and the session that asks its cards.
@MainActor @dynamicMemberLookup final class Review {
    let plan: RecallPlan
    let session: RecallSession

    init(_ study: StudyModel, _ exams: ExamPlanModel) {
        plan = RecallPlan(study: study, exams: exams)
        session = RecallSession(.review, study: study, plan: plan)
        if !plan.isUnreadable { open() }
    }

    init(_ models: ScreenModels) {
        (plan, session) = (models.plan, models.review)
        if !plan.isUnreadable, session.card == nil { open() }
    }

    subscript<Value>(dynamicMember path: KeyPath<RecallPlan, Value>) -> Value { plan[keyPath: path] }
    var card: FactCard? { session.card?.fact }
    var text: String { get { session.text } set { session.text = newValue } }
    var result: RecallSession.Result? { session.result }
    var isRevealed: Bool { session.isRevealed }
    var reason: String? { session.card == nil ? nil : session.reason }
    var notice: RecallSession.Notice? { session.notice }
    var undoAction: RecallAction? { session.undoAction }
    var actions: [RecallAction] { session.actions }
    var markActions: [RecallAction] { session.markActions }
    var hasCards: Bool { plan.schedule?.cards.all.isEmpty == false }
    var waitingForRetry: Int { plan.retries.count }
    var line: String { plan.today(isStarted: false).line }
    var note: String? { plan.today(isStarted: false).note }
    /// For example "3 due, 10 new".
    var status: String {
        let counts = [(plan.offer?.due.count ?? 0, "due"), (plan.offer?.new.count ?? 0, "new")].filter { $0.0 > 0 }
        return counts.isEmpty ? "Nothing due" : counts.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }

    /// Opening the screen. Misses that wait for other cards stay until they are asked for.
    private func open() { if plan.next != nil || session.isPaused { session.startReview() } }
    func refresh() { session.refresh(); if session.card == nil { open() } }
    func check() { session.check() }
    func next() { session.next() }
    func reveal() { session.reveal() }
    func rate(_ grade: SelfGrade) { session.rate(grade) }
    func claim() { session.claim() }
    func mark(_ mark: FactMark) { session.mark(mark) }
    func undo() { session.undo() }
    func retryMissed() { session.retryMissed() }
    func listActions(_ card: FactCard) -> [RecallAction] {
        plan.listActions(card).map { action in RecallAction(title: action.title) { action.run(); self.refresh() } }
    }
    func set(_ mark: FactMark, _ id: String, _ isOn: Bool) { plan.set(mark, id, isOn); refresh() }
    func askForMore() { plan.askForMore(); refresh() }

    /// Presses a button that the screen shows.
    func press(_ title: String) {
        if title == "Retry" { retryMissed(); return }
        let more = plan.today(isStarted: false).more.map { [RecallAction(title: $0) { self.askForMore() }] } ?? []
        let action = (actions + markActions + [undoAction].compactMap { $0 } + more).first { $0.title == title }
        #expect(action?.isEnabled == true, "\(title)")
        action?.run()
    }
}

@MainActor extension RecallSession {
    /// Types the right answer to a card about a structure, or a wrong one, and checks it.
    func answer(_ right: Bool = true) {
        switch card?.kind {
        case .aminoAcid(let question): text = right ? question.item.acceptedAnswers[0] : question.asksForCode ? (question.item.acceptedAnswers[0] == "G" ? "A" : "G") : question.item.acceptedAnswers[0] == "Glycine" ? "Alanine" : "Glycine"
        case .group(let group): text = right ? group.name : group.id == "fg.ketone" ? "ester" : "ketone"
        case .molecule(let molecule): if right { text = molecule.item.acceptedAnswers[0].components(separatedBy: ", ").last!; molecule.item.acceptedAnswers[0].components(separatedBy: ", ").dropLast().forEach { add($0) } } else { text = "thiol" }
        default: break
        }
        check()
        #expect(result?.isRight == right)
    }
    private func add(_ name: String) { let last = text; text = name; submitEntry(); text = last }

    func answerAndMoveOn(_ right: Bool = true) {
        if card?.exercise == .draw { reveal(); rate(right ? .matched : .missed) } else { answer(right); next() }
    }
}

/// One topic's practice on its own plan.
@MainActor func topicSession(_ study: StudyModel, _ exercise: RecallExercise?, topicID: String = AminoAcidDeck.topicID, length: Int = 100) -> RecallSession {
    let session = RecallSession(.topic, study: study, plan: RecallPlan(study: study, exams: ExamPlanModel(study: study)))
    if exercise != nil || length != 100 { session.start(topicID: topicID, exercise, length: length) }
    return session
}

extension ScreenModels {
    /// Today's review, opened.
    var daily: Review { Review(self) }
}
