import DendriteCore
import Foundation
import Observation

/// Study sessions on one topic: choosing, answering and the report. Every step is saved as it happens, so a relaunch
/// continues where the student was.
@MainActor @Observable
final class PracticeModel {
    enum Screen: Equatable {
        case choosing, question, report
        /// No new question is left. The count is how many missed ones could be reviewed now.
        case outOfQuestions(reviews: Int)
    }

    struct TopicGroup: Identifiable {
        struct Row: Identifiable {
            let id, name: String
            let standing: QuestionBank.Standing
        }
        let id, name: String
        let topics: [Row]
    }

    private let study: StudyModel
    private let generation: Int
    private(set) var bank: QuestionBank
    private(set) var screen = Screen.choosing
    /// The one in progress, or the one being reported.
    private(set) var session: PracticeSession?
    private(set) var current: QuestionUse?
    private(set) var notice: String?
    /// Moves on when the app returns, so topics show what is due today.
    private(set) var now: StudyMoment
    /// When the time still to be added started. `nil` while the session is off screen.
    @ObservationIgnored private var runningSince: StudyMoment?
    @ObservationIgnored private var isOnScreen = false

    init(study: StudyModel) {
        self.study = study
        (generation, now) = (study.generation, study.now())
        do { bank = QuestionBank(try study.store.bank()) } catch {
            bank = QuestionBank(BankSnapshot())
            study.saveFailed = true
        }
        guard let open = bank.openSession else { return }
        session = open
        if let last = bank.record.uses.last(where: { $0.sessionID == open.id }), bank.question(last.questionID) != nil {
            (current, screen) = (last, .question)
        } else {
            advance()
        }
    }

    // MARK: What the screens show

    /// While this is false the app shows no way into sessions.
    var hasQuestions: Bool { !bank.questions.isEmpty || !bank.hidden.isEmpty }

    var summary: String {
        if let session, session.ended == nil { return "Resume \(name(of: session.topicID))" }
        return "Pick a topic and a time"
    }

    func name(of topicID: String) -> String { study.starter?.syllabus.topics.first { $0.id == topicID }?.name ?? "This topic" }

    /// Topics with questions, by exam category.
    var groups: [TopicGroup] {
        guard let syllabus = study.starter?.syllabus else { return [] }
        let used = Set(bank.questions.map(\.topicID))
        let topics = Dictionary(grouping: syllabus.topics.filter { used.contains($0.id) }, by: \.categoryID)
        return syllabus.categories.compactMap { category in
            topics[category.id].map { topics in
                TopicGroup(id: category.id, name: category.name, topics: topics.map {
                    .init(id: $0.id, name: $0.name, standing: bank.standing($0.id, at: now))
                })
            }
        }
    }

    var question: BankQuestion? { current.flatMap { bank.question($0.questionID) } }
    var isNew: Bool { current.map(bank.isNew) ?? true }
    /// Counts the one on screen, and leaves out hidden ones.
    var number: Int { bank.record.uses.count { $0.sessionID == session?.id && bank.question($0.questionID) != nil } }
    var report: SessionReport? { session.map(bank.report) }

    /// The latest finished session that has results to show.
    var lastReported: PracticeSession? { bank.record.sessions.last { $0.ended != nil && !bank.report(on: $0).items.isEmpty } }

    /// `nil` when the session has no limit.
    var millisecondsLeft: Int? { timed(at: study.now())?.millisecondsLeft }

    // MARK: Time

    /// The session including the time since it was last saved.
    private func timed(at moment: StudyMoment) -> PracticeSession? {
        guard var session else { return nil }
        // Never negative, in case the clock was moved back.
        if let runningSince { session.activeMilliseconds += max(0, Int(moment.millisecondsSince1970 - runningSince.millisecondsSince1970)) }
        return session
    }

    func appeared() {
        isOnScreen = true
        refresh()
    }

    func disappeared() {
        pause()
        isOnScreen = false
    }

    /// The app came to the front, or the day changed.
    func refresh() {
        now = study.now()
        if isOnScreen, session?.ended == nil, runningSince == nil { runningSince = now }
    }

    /// Time away from the session does not count.
    func pause() {
        guard runningSince != nil else { return }
        if session?.ended == nil { save() }
        runningSince = nil
    }

    // MARK: Practicing

    func start(_ topicID: String, _ length: PracticeLength) {
        now = study.now()
        let standing = bank.standing(topicID, at: now)
        guard session == nil || session?.ended != nil, standing.unused + standing.due > 0 else { return }
        let previous = (session, runningSince)
        session = PracticeSession(id: UUID().uuidString, topicID: topicID, length: length, isReviewOnly: standing.unused == 0, started: now)
        (runningSince, notice) = (isOnScreen ? now : nil, nil)
        if !advance() { (session, runningSince) = previous }
    }

    func showHint() {
        guard var use = current, use.optionID == nil, !use.wasHinted else { return }
        (use.wasHinted, use.used) = (true, study.now())
        if save(use: use) { current = use }
    }

    /// Only the first answer counts.
    func answer(_ optionID: String) {
        guard var use = current, use.optionID == nil, question?.content.options.contains(where: { $0.id == optionID }) == true else { return }
        (use.optionID, use.used) = (optionID, study.now())
        if save(use: use) { (current, notice) = (use, nil) }
    }

    func next() {
        guard current?.optionID != nil else { return }
        notice = nil
        advance()
    }

    /// Goes on with missed questions once the new ones run out.
    func acceptReview() {
        guard case .outOfQuestions(let reviews) = screen, reviews > 0, save({ $0.isReviewOnly = true }) else { return }
        advance()
    }

    @discardableResult
    private func advance() -> Bool {
        let moment = study.now()
        guard let session = timed(at: moment) else { return false }
        if session.millisecondsLeft == 0 { return finish() }
        switch bank.next(in: session, at: moment) {
        case .question(let question):
            let use = QuestionUse(sessionID: session.id, questionID: question.id, used: moment)
            guard save(use: use) else { return false }
            (current, screen) = (use, .question)
        case .offerReview(let count): (current, screen) = (nil, .outOfQuestions(reviews: count))
        case .nothingLeft: (current, screen) = (nil, .outOfQuestions(reviews: 0))
        }
        return true
    }

    @discardableResult
    func finish() -> Bool {
        let moment = study.now()
        guard session?.ended == nil, save({ $0.ended = moment }) else { return false }
        (current, runningSince, now) = (nil, nil, moment)
        if report?.items.isEmpty ?? true {
            (session, screen, notice) = (nil, .choosing, "You didn’t answer any questions, so there’s no report.")
        } else {
            screen = .report
        }
        return true
    }

    func showLastReport() {
        guard screen == .choosing, let last = lastReported else { return }
        (session, screen, notice) = (last, .report, nil)
    }

    func closeReport() {
        guard screen == .report else { return }
        (session, screen, notice, now) = (nil, .choosing, nil, study.now())
    }

    // MARK: Questions that look wrong

    /// Hides a question everywhere and leaves it out of every result.
    func hide(_ questionID: String) {
        guard setFlag(questionID, study.now()) else { return }
        notice = "Hidden, and left out of your results. You can bring it back from Hidden questions."
        if current?.questionID == questionID { advance() }
    }

    func bringBack(_ questionID: String) { _ = setFlag(questionID, nil) }

    private func setFlag(_ questionID: String, _ moment: StudyMoment?) -> Bool {
        write { try study.store.setFlag(questionID, moment) } then: { $0.flags[questionID] = moment }
    }

    // MARK: Saving

    /// Saves the session with its time so far, and one question's use when given.
    @discardableResult
    private func save(_ change: (inout PracticeSession) -> Void = { _ in }, use: QuestionUse? = nil) -> Bool {
        let moment = study.now()
        guard var updated = timed(at: moment) else { return false }
        change(&updated)
        guard write({ try study.store.saveSession(updated, use: use) }, then: { $0.save(updated, use: use) }) else { return false }
        session = updated
        if runningSince != nil { runningSince = moment }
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
        bank = QuestionBank(record)
        return true
    }
}
