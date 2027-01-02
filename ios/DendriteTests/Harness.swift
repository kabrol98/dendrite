import DendriteCore
import Foundation
import SQLite3
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Waits for something that should happen soon. A slow machine can miss it, so this fails instead of hanging the whole run.
@MainActor func wait(for what: Comment, until isReady: () -> Bool) async throws {
    // In a full run, other tests can hold the main thread for minutes, and then what this waits for can't happen either. So time alone
    // doesn't end it: it must also have looked this often, which it can only do while the main thread is free now and then.
    let deadline = ContinuousClock.now + .seconds(60)
    var looks = 0
    while !isReady(), looks < 2000 || ContinuousClock.now < deadline { looks += 1; try await Task.sleep(for: .milliseconds(5)) }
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

/// Reads a page as VoiceOver does. SwiftUI only builds that tree while something asks for it.
@MainActor enum ScreenReader {
    struct Element: Equatable { let (label, frame, isButton): (String, CGRect, Bool) }

    /// Switches accessibility on, once for the whole run, and waits until it works. Call it before reading.
    /// What is in a scroll view stays out of the tree until the main actor has been free once after the switch. Waiting in a run loop
    /// doesn't free it, so a test that read its pages without a pause found every one empty if it was the first to read any.
    static func turnOn() async throws {
        let problem = await start.value
        try #require(problem == nil, "Accessibility did not switch on, so no page can be read: \(problem ?? "")")
    }

    /// What went wrong, if anything did.
    private static let start = Task<String?, Never> { @MainActor in
        typealias Switch = @convention(c) (Bool) -> Void
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") else { return "iOS no longer has the switch" }
        unsafeBitCast(symbol, to: Switch.self)(true)
        // As in `wait(for:)`, other tests can hold the main thread, so time alone doesn't end this.
        let begin = ContinuousClock.now
        var tries = 0
        while tries < 100 || begin.duration(to: .now) < .seconds(60) {
            tries += 1
            if await canReadAButton() { return nil }
        }
        return "a button in a scroll view was not found in \(tries) tries over \(begin.duration(to: .now))"
    }

    /// In a scroll view, since a button by itself is found before one in there is.
    private static func canReadAButton() async -> Bool {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            try? await Task.sleep(for: .milliseconds(50))
            return false
        }
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        window.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        window.rootViewController = UIHostingController(rootView: ScrollView { Button("Known button") {} })
        window.isHidden = false
        window.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(50))
        window.layoutIfNeeded()
        return elements(in: window).contains { $0.label == "Known button" && $0.isButton }
    }

    /// The window and everything in it, in VoiceOver's order.
    static func objects(in window: UIWindow) -> [NSObject] {
        var (found, seen): ([NSObject], Set<ObjectIdentifier>) = ([], [])
        func visit(_ object: NSObject, _ depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return }
            found.append(object)
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 { for index in 0..<count { (object.accessibilityElement(at: index) as? NSObject).map { visit($0, depth + 1) } } }
            for child in object.accessibilityElements ?? [] { (child as? NSObject).map { visit($0, depth + 1) } }
            if let view = object as? UIView { view.subviews.forEach { visit($0, depth + 1) } }
        }
        visit(window, 0)
        return found
    }

    /// What VoiceOver reaches right now, with its frame in the window.
    static func elements(in window: UIWindow) -> [Element] { objects(in: window).filter(\.isAccessibilityElement).map { element($0, in: window) } }

    static func element(_ object: NSObject, in window: UIWindow) -> Element {
        Element(label: object.accessibilityLabel ?? "", frame: window.convert(object.accessibilityFrame, from: nil), isButton: object.accessibilityTraits.contains(.button))
    }

    /// What VoiceOver reaches once there is something and it stays the same, which can take seconds on a slow machine. A page that stays
    /// empty is returned empty. This never lets another test in between, so the page is still as the test left it.
    static func settled(_ window: UIWindow, _ read: (UIWindow) -> [Element] = { elements(in: $0) }) -> [Element] {
        let deadline = ContinuousClock.now + .seconds(5)
        var (found, looks) = (read(window), 0)
        while looks < 40 || ContinuousClock.now < deadline {
            looks += 1
            let last = found
            window.layoutIfNeeded()
            RunLoop.main.run(until: .now + 0.05)
            found = read(window)
            if !found.isEmpty, found == last { break }
        }
        return found
    }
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
            let sheet = opened.count
            Task {
                // No time limit: other tests can hold the main thread, which this needs too, for minutes. A callback that gave up
                // would leave the sign-in waiting forever, so one that fails closes the sheet.
                let status = await LoopbackServer.get(port: UInt16(callback.port!), target: callback.path + "?" + callback.percentEncodedQuery!, timeout: nil)
                if status == nil, sheet == opened.count { onEnd() }
            }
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



/// A clock the test moves by hand.
@MainActor final class StudyClock {
    var date = try! Date("2026-12-30T20:00:00Z", strategy: .iso8601)
    var zone = TimeZone(identifier: "America/New_York")!
    var now: StudyMoment { StudyMoment(date, in: zone) }
    /// Changing `date` alone is like changing the time in Settings.
    private(set) var uptime = ContinuousClock.now
    func advance(days: Int = 0, minutes: Int = 0) {
        let seconds = days * 86_400 + minutes * 60
        date += Double(seconds)
        uptime += .seconds(seconds)
    }
}

@MainActor final class FakeTutor: TutorService {
    var chunks = ["Ribosomes ", "read mRNA."]
    var signInID: String?
    var failure: (any Error)?
    /// Runs before the answer ends.
    var whileReplying: (() -> Void)?
    private(set) var prompts: [ChatPrompt] = []
    func reply(to chat: ChatPrompt, willSend: @escaping @MainActor () throws -> Void, onText: @escaping @MainActor (String) -> Void) async throws {
        try willSend()
        prompts.append(chat)
        chunks.forEach(onText)
        whileReplying?()
        if let failure { throw failure }
    }
}

/// A second connection that keeps the database locked.
struct Lock {
    let path: String
    init(_ path: String) { self.path = path }
    func hold(_ work: () throws -> Void) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(path, &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
        try work()
    }
}

/// An in-memory store that can refuse new observations or settings, as when the iPad is full.
final class FailingStore: StudyStore, @unchecked Sendable {
    private let store = InMemoryStudyStore()
    var failsToAppend = false, failsToSaveSettings = false, failsToReadSettings = false, failsToStartSessions = false, failsToReadPassages = false, failsToReadBank = false
    /// Saving any of these fails, and whatever is saved with them.
    var settingsToFail: Set<String> = []
    /// How many of the next reads of passages fail.
    var passageReadsToFail = 0

    func append(_ observations: [StudyObservation], with setting: SettingChange?) throws {
        if failsToAppend { throw CocoaError(.fileWriteOutOfSpace) }
        try store.append(observations, with: setting)
    }
    func snapshot() throws -> StudySnapshot { store.snapshot() }
    func saveCurriculum(_ curriculum: Curriculum) throws { try store.saveCurriculum(curriculum) }
    func saveCards(_ cards: [ReviewCard]) throws { try store.saveCards(cards) }
    func deleteObservation(id: String) throws { try store.deleteObservation(id: id) }
    func deleteAll() throws { store.deleteAll() }
    func setting(_ key: String) throws -> Data? {
        if failsToReadSettings { throw CocoaError(.fileReadUnknown) }
        return store.setting(key)
    }
    func saveSettings(_ settings: [SettingChange]) throws {
        if settings.contains(where: { settingsToFail.contains($0.key) }) { throw CocoaError(.fileWriteOutOfSpace) }
        for setting in settings { try saveSetting(setting.key, setting.value) }
    }
    func saveSetting(_ key: String, _ value: Data?) throws {
        if failsToSaveSettings || settingsToFail.contains(key) { throw CocoaError(.fileWriteOutOfSpace) }
        store.saveSetting(key, value)
    }
    func messages(in conversationID: String) throws -> [ChatMessage] { store.messages(in: conversationID) }
    func saveMessages(_ messages: [ChatMessage]) throws { store.saveMessages(messages) }
    func deleteMessages(in conversationID: String) throws { store.deleteMessages(in: conversationID) }
    func bank() throws -> BankSnapshot {
        if failsToReadBank { throw CocoaError(.fileReadUnknown) }
        return store.bank()
    }
    func saveStarterQuestions(_ questions: [BankQuestion]) throws { store.saveStarterQuestions(questions) }
    func addGeneratedQuestions(_ questions: [SessionQuestion], topicID: String) throws -> [BankQuestion] { try store.addGeneratedQuestions(questions, topicID: topicID) }
    func saveSession(_ session: PracticeSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)?, with settings: [SettingChange]) throws {
        if settings.contains(where: { failsToSaveSettings || settingsToFail.contains($0.key) }) { throw CocoaError(.fileWriteOutOfSpace) }
        try store.saveSession(session, use: use, hiding: flag, with: settings)
    }
    func startSession(_ session: PracticeSession, uses: [QuestionUse]) throws {
        if failsToStartSessions { throw CocoaError(.fileWriteOutOfSpace) }
        try store.startSession(session, uses: uses)
    }
    func setFlag(_ questionID: String, _ flagged: StudyMoment?) throws { try store.setFlag(questionID, flagged) }
    func passages() throws -> PassageRecord {
        if passageReadsToFail > 0 { passageReadsToFail -= 1; throw CocoaError(.fileReadUnknown) }
        if failsToReadPassages { throw CocoaError(.fileReadUnknown) }
        return store.passages()
    }
    func isInTimedSection() throws -> Bool {
        if failsToReadPassages { throw CocoaError(.fileReadUnknown) }
        return store.isInTimedSection()
    }
    func startPassages(_ session: PassageSession, reserving uses: [QuestionUse]) throws { try store.startPassages(session, reserving: uses) }
    func savePassages(_ session: PassageSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)?) throws {
        store.savePassages(session, use: use, hiding: flag)
    }
    func saveTimed(_ session: PassageSession, use: QuestionUse?, mark: PassageMark?, with setting: SettingChange?) throws {
        if failsToAppend { throw CocoaError(.fileWriteOutOfSpace) }
        store.saveTimed(session, use: use, mark: mark, with: setting)
    }
    func facts() throws -> FactRecord { store.facts() }
    func append(_ review: FactReview, with change: MarkChange?) throws { try store.append(review, with: change) }
    func setClaimed(_ isClaimed: Bool, _ reviewID: String, with change: MarkChange?) throws { try store.setClaimed(isClaimed, reviewID, with: change) }
    func setMark(_ mark: FactMark, _ cardID: String, _ moment: StudyMoment?) throws { store.setMark(mark, cardID, moment) }
    func mistakeLog() throws -> MistakeLog { store.mistakeLog() }
    func saveMistake(_ mistake: ExamMistake, on exam: LoggedExam?, with setting: SettingChange?) throws { try store.saveMistake(mistake, on: exam, with: setting) }
    func updateLoggedExam(_ exam: LoggedExam) throws { store.updateLoggedExam(exam) }
    func deleteMistake(_ id: String, with setting: SettingChange?) throws { store.deleteMistake(id, with: setting) }
    func deleteMistakes(in examID: String, with setting: SettingChange?) throws { store.deleteMistakes(in: examID, with: setting) }
}

/// Replies with a script, one entry per request, and with the demo's good reply once it is used up.
@MainActor final class GapTutor: TutorService {
    enum Reply { case text(String), fields([String: Any]), failure(any Error), hang }
    var script: [Reply] = []
    var signInID: String?
    /// Runs while a request is on its way.
    var during: () -> Void = {}
    private(set) var prompts: [ChatPrompt] = []
    var names: [String] { prompts.map { $0.format?.name ?? "" } }

    func reply(to chat: ChatPrompt, willSend: @escaping @MainActor () throws -> Void, onText: @escaping @MainActor (String) -> Void) async throws {
        try willSend()
        prompts.append(chat)
        during()
        let name = try #require(chat.format?.name)
        switch script.isEmpty ? .fields(MockProvider.goodGapReply(name)!) : script.removeFirst() {
        case .text(let text): onText(text)
        case .fields(let fields): onText(String(decoding: MockProvider.json(fields), as: UTF8.self))
        case .failure(let error): throw error
        case .hang: try await Task.sleep(for: .seconds(20))
        }
    }
}

extension StudyIdeas {
    /// Ideas for the demo's sums, by whether the number is odd, and one for every card.
    @MainActor static func demo(_ study: StudyModel, mixUp: (String) -> String = { "Made-up \($0) mix-up." }) throws -> [StudyIdeas] {
        let library = try #require(study.factCards), questions = try #require(study.starter).questions
        let parents = Dictionary(uniqueKeysWithValues: library.syllabus.topics.map { ($0.id, $0) })
        func broad(_ id: String) -> String { parents[id]?.parentID.map(broad) ?? id }
        func isHere(_ id: String) -> Bool { parents[broad(id)]?.categoryID == "1A" }
        let tagged = questions.filter { isHere($0.topicID) }, cards = library.cards.filter { isHere($0.topicID) }
        let topics = Set(tagged.map(\.topicID) + cards.map { broad($0.topicID) })
        let file: [String: Any] = [
            "schema_version": 1, "category": "1A",
            "topics": Dictionary(uniqueKeysWithValues: topics.map { ($0, ["odd", "even", "other"].map { ["id": $0, "name": "The \($0) idea", "mix_up": mixUp($0)] }) }),
            "questions": Dictionary(uniqueKeysWithValues: tagged.map { ($0.id, "\($0.topicID).\(Int($0.id.split(separator: "_").last!)!.isMultiple(of: 2) ? "even" : "odd")") }),
            "cards": Dictionary(uniqueKeysWithValues: cards.map { ($0.id, "\(broad($0.topicID)).other") }),
        ]
        return [try StudyIdeas(library: library, questions: questions, files: [MockProvider.json(file)], worked: study.starter?.worked ?? [])]
    }
}
