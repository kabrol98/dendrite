import DendriteCore
import Foundation
import Observation

/// Study sessions on one topic, or on every question that is due again: choosing, answering and the report. Every step is saved as it happens, so a relaunch
/// continues where the student was.
@MainActor @Observable
public final class PracticeModel: QuestionAnswering {
    public enum Screen: Equatable {
        case choosing, question, report
        /// No new question is left. The count is how many could be reviewed now.
        case outOfQuestions(reviews: Int)
    }

    public struct TopicGroup: Identifiable {
        public struct Row: Identifiable {
            public let id, name: String
            public let standing: QuestionBank.Standing
        }
        public let id, name: String
        /// The exam section it belongs to.
        public let section: String
        public let topics: [Row]
    }

    public struct Notice: Equatable {
        public let text: String
        /// The question just hidden, while that can be undone from the notice.
        public var hidden: String?
    }

    /// Where to continue after a relaunch when it is not the question shown last, as after Undo.
    private struct Place: Codable, Equatable { let session, question: String }

    public let study: StudyModel
    private let generation: Int
    public private(set) var bank: QuestionBank { didSet { changes += 1 } }
    /// Counts every change to `bank`.
    public private(set) var changes = 0
    /// The saved questions could not be read yet, so `bank` is empty.
    public private(set) var isUnreadable = true
    public private(set) var screen = Screen.choosing
    /// The one in progress, or the one being reported.
    public private(set) var session: PracticeSession?
    public private(set) var current: QuestionUse? { didSet { rememberPlace() } }
    /// The option selected but not checked yet, which can still change. Not saved: a relaunch asks again.
    public private(set) var picked: String?
    public private(set) var notice: Notice?
    /// The topic a finished lesson or Progress led here for, selected until the student picks another or leaves.
    public private(set) var suggestedTopicID: String?
    /// Moves on when the app returns, so topics show what is due today.
    public private(set) var now: StudyMoment
    /// When the time still to be added started. `nil` while the session is off screen.
    @ObservationIgnored private var runningSince: ContinuousClock.Instant?
    @ObservationIgnored private var isOnScreen = false
    @ObservationIgnored private var place: Place?
    /// A sheet hides the session, such as Profile.
    @ObservationIgnored public var isCovered = false { didSet { if isCovered { pause() } else { refresh() } } }
    @ObservationIgnored private var reloading: Task<Void, Never>?
    /// The last try to read the saved answers failed. Another follows within a second.
    public private(set) var isBehind = false
    @ObservationIgnored private var asking: Task<Void, Never>?
    /// Measures session time, which a change to the iPad's date or time must not affect.
    @ObservationIgnored private let uptime: () -> ContinuousClock.Instant

    public init(study: StudyModel, uptime: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.study = study
        self.uptime = uptime
        (generation, now) = (study.generation, study.now())
        bank = QuestionBank(BankSnapshot())
        reload()
    }

    /// Returns to the saved session.
    private func resume() {
        place = study.load(Self.placeKey)
        guard session == nil, let open = bank.openSession else { return }
        session = open
        if let use = bank.uses(in: open.id).first(where: { place == Place(session: open.id, question: $0.questionID) }) {
            (current, screen) = (use, .question)
        } else if let last = bank.record.uses.last(where: { $0.sessionID == open.id }), bank.question(last.questionID) != nil {
            (current, screen) = (last, .question)
        } else {
            advance()
        }
    }

    /// Takes in one hint or answer in a passage. Reading everything again for it would take longer with every answer.
    public func add(_ use: QuestionUse, to question: Passage.Question, in session: PassageSession) {
        guard study.generation == generation, !isUnreadable else { return }
        var record = bank.record
        if record.add(use, to: question, in: session) { bank = QuestionBank(record, discussed: study.discussed) } else { reload() }
    }

    /// Takes in what was answered or hidden in a passage. If it can't be read now, it tries again until it can.
    public func reload() {
        reloading?.cancel()
        guard study.generation == generation else { return }
        guard let saved = try? study.bankSnapshot(), (try? study.store.isInTimedSection()) != nil else {
            isBehind = true
            reloading = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                self?.reload()
            }
            return
        }
        bank = QuestionBank(saved, discussed: study.discussed)
        isBehind = false
        if isUnreadable {
            isUnreadable = false
            resume()
        }
        // The question on screen was hidden there.
        if screen == .question, question == nil { advance() }
    }

    // MARK: What the screens show

    /// While this is false the app shows no way into sessions.
    public var hasQuestions: Bool { !bank.questions.isEmpty || !bank.hidden.isEmpty }

    public var summary: String {
        if let session, session.ended == nil { return "Resume \(name(of: session.topicID))" }
        return "Pick a topic and a time"
    }

    public var tutorName: String { study.preferences.tutorName }

    /// How many questions can come back now, in every topic.
    public var dueCount: Int { bank.reviews(at: now).count(where: \.isDue) }

    /// Reads well inside a sentence. A review across topics has no topic name.
    public func name(of topicID: String) -> String { topicID == PracticeSession.allTopics ? "your review" : topicID == PracticeSession.checkUp ? "your check-up" : study.starter?.syllabus.topics.first { $0.id == topicID }?.name ?? "This topic" }

    /// Topics with questions, by exam category. Goes through the whole bank, so read it once per screen update.
    public var groups: [TopicGroup] {
        guard let syllabus = study.starter?.syllabus else { return [] }
        let standings = bank.standings(at: now)
        let topics = Dictionary(grouping: syllabus.topics.filter { standings[$0.id] != nil }, by: \.categoryID)
        return syllabus.categories.compactMap { category in
            topics[category.id].map { topics in
                TopicGroup(id: category.id, name: category.name, section: ExamSection(rawValue: category.section)?.title ?? "", topics: topics.map { .init(id: $0.id, name: $0.name, standing: standings[$0.id]!) })
            }
        }
    }

    public var question: BankQuestion? { current.flatMap { bank.question($0.questionID) } }
    /// What the question on screen is about, when it came from a passage.
    public var passage: Passage? { question?.passageID.flatMap(study.passage) }
    public var isNew: Bool { current.map(bank.isNew) ?? true }
    /// The place of the one on screen, leaving out hidden ones.
    public var number: Int { session.flatMap { bank.uses(in: $0.id).firstIndex { $0.questionID == current?.questionID } }.map { $0 + 1 } ?? 0 }
    /// How many a check-up has, without hidden ones.
    public var questionCount: Int { session.map { bank.uses(in: $0.id).count } ?? 0 }
    public var report: SessionReport? { session.map(bank.report) }

    /// The latest finished session that has results to show.
    public var lastReported: PracticeSession? { bank.record.sessions.last { $0.ended != nil && !bank.report(on: $0).items.isEmpty } }

    /// `nil` when the session has no limit.
    public var millisecondsLeft: Int? { timed(at: uptime())?.millisecondsLeft }

    /// Neither a session nor a report is open, so new questions cannot change what the student is in the middle of.
    public var isIdle: Bool { session == nil }

    // MARK: Time

    /// The session including the time since it was last saved.
    private func timed(at instant: ContinuousClock.Instant) -> PracticeSession? {
        guard var session else { return nil }
        if let runningSince { session.activeMilliseconds += Int((instant - runningSince) / .milliseconds(1)) }
        return session
    }

    public func appeared() {
        isOnScreen = true
        refresh()
        showedReport()
    }

    public func disappeared() {
        pause()
        suggestedTopicID = nil
        isOnScreen = false
    }

    /// The app came to the front, or the day changed.
    public func refresh() {
        now = study.now()
        if isOnScreen, !isCovered { showedOvernight() }
        finishIfUsedUp()
        if isOnScreen, !isCovered, session?.ended == nil, runningSince == nil { runningSince = uptime() }
    }

    /// A session never repeats a question, so one with nothing left cannot ask what is due on a later day. A new one can.
    private func finishIfUsedUp() {
        guard screen == .outOfQuestions(reviews: 0), let session, dueCount > 0,
              now.days(since: bank.uses(in: session.id).map(\.used).max { $0.millisecondsSince1970 < $1.millisecondsSince1970 } ?? session.started) != 0 else { return }
        finish()
    }

    /// Time away from the session does not count.
    public func pause() {
        guard runningSince != nil else { return }
        if session?.ended == nil { save() }
        runningSince = nil
    }

    // MARK: Practicing

    /// Opens on the chooser with this topic selected. An open session stays as it is.
    public func suggest(_ topicID: String) {
        closeReport()
        if screen == .choosing { suggestedTopicID = topicID }
    }

    /// - Parameter isPlanned: from Your week, whose time leaves out passages.
    public func start(_ topicID: String, _ length: PracticeLength, isPlanned: Bool = false) {
        now = study.now()
        let standing = bank.standing(topicID, at: now)
        guard standing.unused + standing.due > 0 else { return }
        begin(PracticeSession(id: isPlanned ? PracticeSession.newPlannedID(UUID().uuidString) : UUID().uuidString, topicID: topicID, length: length, isReviewOnly: standing.unused == 0, started: now))
    }

    /// Reviews every question that is due, whatever its topic: misses first, and the oldest first.
    public func startReview() {
        now = study.now()
        guard dueCount > 0 else { return }
        begin(PracticeSession(id: UUID().uuidString, topicID: PracticeSession.allTopics, length: .freestyle, isReviewOnly: true, started: now))
    }

    /// One question on each topic, which are all saved now.
    public func startCheckUp(_ questions: [BankQuestion]) {
        now = study.now()
        let new = PracticeSession(id: UUID().uuidString, topicID: PracticeSession.checkUp, length: .freestyle, started: now)
        let uses = questions.map { QuestionUse(sessionID: new.id, questionID: $0.id, used: now) }
        guard isIdle, !uses.isEmpty else { return }
        guard write({ try study.store.startSession(new, uses: uses) }, then: { record in
            record.save(new, use: nil)
            for use in uses { record.save(new, use: use) }
        }) else { return }
        // All of it is saved, so showing the first one needs no other write that could fail.
        (session, current, picked, screen) = (new, uses[0], nil, .question)
        (runningSince, notice) = (isOnScreen && !isCovered ? uptime() : nil, nil)
    }

    private func begin(_ new: PracticeSession) {
        guard session == nil || session?.ended != nil else { return }
        let previous = (session, runningSince)
        session = new
        (runningSince, notice) = (isOnScreen && !isCovered ? uptime() : nil, nil)
        if !advance() { (session, runningSince) = previous }
    }

    public func showHint() {
        guard var use = current, use.optionID == nil, !use.wasHinted else { return }
        (use.wasHinted, use.used) = (true, study.now())
        if save(use: use) { current = use }
    }

    public func pick(_ optionID: String) {
        guard current?.optionID == nil, question?.content.options.contains(where: { $0.id == optionID }) == true else { return }
        picked = optionID
    }

    /// Makes the selected option the answer.
    public func check() { if let picked { answer(picked) } }

    /// Only the first answer counts.
    public func answer(_ optionID: String) {
        guard var use = current, use.optionID == nil, question?.content.options.contains(where: { $0.id == optionID }) == true else { return }
        (use.optionID, use.used) = (optionID, study.now())
        if save(use: use) { (current, notice, picked) = (use, nil, nil) }
    }

    public func next() {
        guard current?.optionID != nil else { return }
        notice = nil
        advance()
    }

    /// Goes on with reviews once the new ones run out.
    public func acceptReview() {
        guard case .outOfQuestions(let reviews) = screen, reviews > 0, save({ $0.isReviewOnly = true }) else { return }
        advance()
    }

    /// Shows what comes next. Hiding the question on screen is part of the same write, so a failure leaves it there.
    @discardableResult
    private func advance(hiding id: String? = nil) -> Bool {
        let moment = study.now()
        guard let session = timed(at: uptime()) else { return false }
        if session.millisecondsLeft == 0 { return finish(hiding: id) }
        defer { picked = nil }
        var record = bank.record
        if let id { record.flags[id] = moment }
        switch (id == nil ? bank : QuestionBank(record, discussed: study.discussed)).next(in: session, at: moment) {
        case .question(let question):
            let use = bank.uses(in: session.id).first { $0.questionID == question.id }
                ?? QuestionUse(sessionID: session.id, questionID: question.id, used: moment)
            guard save(use: use, hiding: id) else { return false }
            (current, screen) = (use, .question)
        case .offerReview(let count):
            guard id == nil || save(hiding: id) else { return false }
            (current, screen) = (nil, .outOfQuestions(reviews: count))
        case .nothingLeft where session.isCheckUp: return finish(hiding: id)
        case .nothingLeft where QuestionBank(record, discussed: study.discussed).reviews(at: moment).contains { $0.isDue && (session.coversAllTopics || $0.question.topicID == session.topicID) }:
            // What it asked on an earlier day is due again, and a session never repeats a question, so a new one has to.
            return finish(hiding: id)
        case .nothingLeft:
            guard id == nil || save(hiding: id) else { return false }
            (current, screen) = (nil, .outOfQuestions(reviews: 0))
        }
        return true
    }

    @discardableResult
    public func finish() -> Bool { finish(hiding: nil) }

    private func finish(hiding id: String?) -> Bool {
        let moment = study.now()
        guard let sessionID = session?.id, session?.ended == nil, save({ $0.ended = moment }, hiding: id) else { return false }
        (current, picked, runningSince, now) = (nil, nil, nil, moment)
        guard let report, report.items.isEmpty else { screen = .report; return true }
        let answered = bank.record.uses.contains { $0.sessionID == sessionID && $0.optionID != nil }
        let text = (answered ? "Every question you answered is hidden or no longer in the app, so there’s no report." : "You didn’t answer any questions, so there’s no report.")
            + (report.onlyHinted.isEmpty ? "" : " You opened a hint without answering, so that question comes back on a later day.")
        (session, screen, notice) = (nil, .choosing, Notice(text: text, hidden: id ?? notice?.hidden))
        return true
    }

    public func showLastReport() {
        guard screen == .choosing, let last = lastReported else { return }
        (session, screen, notice) = (last, .report, nil)
        showedReport()
    }

    /// Opened again, it gives away answers from an earlier day, like a passage's results. Not when a session has just ended: a review
    /// left overnight ends so that what it missed can be asked again.
    private func showedReport() { if screen == .report, let report { showedAnswers(report.items.map(\.id)) } }

    /// What has been on screen since an earlier day gives its answers away today too. A report that only just ended does not, as above.
    private func showedOvernight() {
        if screen == .question, let current, current.optionID != nil { showedAnswers([current.questionID]) }
        if let ended = session?.ended, now.days(since: ended) != 0 { showedReport() }
    }

    public func closeReport() {
        guard screen == .report else { return }
        (session, screen, notice, now) = (nil, .choosing, nil, study.now())
    }

    // MARK: Questions that look wrong

    /// Hides a question everywhere and leaves it out of every result.
    public func hide(_ questionID: String) {
        guard current?.questionID == questionID ? advance(hiding: questionID) : setFlag(questionID, study.now()) else { return }
        // Finishing without a report has its own notice.
        if screen != .choosing {
            notice = Notice(text: "Hidden, and left out of your results. You can bring it back from Hidden questions.", hidden: questionID)
        }
    }

    public func bringBack(_ questionID: String) {
        if setFlag(questionID, nil), notice?.hidden == questionID { notice = nil }
    }

    /// Brings back the question just hidden, and returns to it unless the next one was already used.
    public func undoHide() {
        guard let id = notice?.hidden, setFlag(id, nil) else { return }
        notice = nil
        guard let session, session.ended == nil, current?.optionID == nil, current?.wasHinted != true,
            let use = bank.uses(in: session.id).first(where: { $0.questionID == id })
        else { return }
        (current, picked, screen) = (use, nil, .question)
    }

    /// Adds questions written with ChatGPT. Returns how many, or throws and changes nothing. The caller reports a failure,
    /// because the student did not ask for this just now.
    public func add(_ questions: [SessionQuestion], topicID: String) throws -> Int {
        guard study.generation == generation else { return 0 }
        let new = try study.store.addGeneratedQuestions(questions, topicID: topicID)
        var record = bank.record
        record.questions += new
        bank = QuestionBank(record, discussed: study.discussed)
        return new.count
    }

    // MARK: Working on gaps

    /// She is seeing these with their answers, so they wait until tomorrow. False if that could not be saved.
    public func goOver(_ itemIDs: [String]) -> Bool {
        guard study.generation == generation, study.discuss(itemIDs) else { return false }
        bank = QuestionBank(bank.record, discussed: study.discussed)
        return true
    }

    /// The answers to these are on screen again. One given today needs nothing, since a second answer that day never counts.
    public func showedAnswers(_ questionIDs: [String]) {
        // Which were answered today isn't known yet.
        guard !isUnreadable else { return }
        let now = study.now(), shown = Set(questionIDs)
        let given = Set(bank.record.uses.filter { shown.contains($0.questionID) && $0.optionID != nil && now.days(since: $0.used) == 0 }.map(\.questionID))
        let new = questionIDs.filter { !given.contains($0) && study.discussed.last($0).map { now.days(since: $0) != 0 } ?? true }
        if !new.isEmpty { _ = goOver(new) }
    }

    /// Its questions wait, and nothing about her studies is sent to ChatGPT meanwhile. Asks the saved section itself each time. The answer is
    /// also yes while that or her saved answers can't be read, and then it tries again until they can.
    public var isInTimedSection: Bool {
        // So that the screens ask again.
        _ = changes
        if isUnreadable || isBehind { return true }
        if let isOpen = try? study.store.isInTimedSection() { return isOpen }
        // Not right away, because a screen may be asking.
        if asking == nil {
            asking = Task { [weak self] in
                self?.asking = nil
                self?.reload()
            }
        }
        return true
    }

    /// Saves an answer given outside the session page. Its session is never open, so it can't get in the way of one that is.
    /// `shown` is when she first saw the question, if that was before now. The settings are saved with the answer, or neither.
    public func save(_ optionID: String, to question: BankQuestion, in sessionID: String, shown: StudyMoment? = nil, with settings: [SettingChange] = []) -> Bool {
        let moment = study.now()
        var session = bank.record.sessions.first { $0.id == sessionID } ?? PracticeSession(id: sessionID, topicID: question.topicID, length: .freestyle, started: shown.map { $0.millisecondsSince1970 < moment.millisecondsSince1970 ? $0 : moment } ?? moment)
        session.ended = moment
        let use = QuestionUse(sessionID: sessionID, questionID: question.id, optionID: optionID, used: moment)
        return write({ try study.store.saveSession(session, use: use, hiding: nil, with: settings) }, then: { $0.save(session, use: use) })
    }

    /// The session in progress, by name.
    public var openName: String? { session.flatMap { $0.ended == nil ? name(of: $0.topicID) : nil } }

    private func setFlag(_ questionID: String, _ moment: StudyMoment?) -> Bool {
        write { try study.store.setFlag(questionID, moment) } then: { $0.flags[questionID] = moment }
    }

    // MARK: Saving

    private static let placeKey = "practice.place"

    /// Not worth an alert if it fails: every answer is saved already, and a relaunch then opens the question shown last.
    private func rememberPlace() {
        guard study.generation == generation else { return }
        let last = bank.record.uses.last { $0.sessionID == session?.id }
        let new = current.flatMap { $0.questionID == last?.questionID ? nil : Place(session: $0.sessionID, question: $0.questionID) }
        guard new != place, (try? study.store.saveSetting(Self.placeKey, new.map { try JSONEncoder().encode($0) })) != nil else { return }
        place = new
    }

    /// Saves the session with its time so far, with one question's use and one to hide when given.
    @discardableResult
    private func save(_ change: (inout PracticeSession) -> Void = { _ in }, use: QuestionUse? = nil, hiding id: String? = nil) -> Bool {
        let (instant, moment) = (uptime(), study.now())
        guard var updated = timed(at: instant) else { return false }
        change(&updated)
        let flag = id.map { (questionID: $0, at: moment) }
        guard write({ try study.store.saveSession(updated, use: use, hiding: flag) }, then: { $0.save(updated, use: use, hiding: flag) })
        else { return false }
        session = updated
        if runningSince != nil { runningSince = instant }
        return true
    }

    /// Changes what is shown only after the store has it. Data that was erased or replaced is never written to.
    private func write(_ change: () throws -> Void, then update: (inout BankSnapshot) -> Void) -> Bool {
        guard study.generation == generation else { return false }
        do { try change() } catch {
            study.saveFailed = true
            return false
        }
        var record = bank.record
        update(&record)
        bank = QuestionBank(record, discussed: study.discussed)
        study.onAnswer()
        return true
    }
}
