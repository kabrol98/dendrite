import Foundation

/// One multiple-choice question kept on the iPad, filed under a broad syllabus topic.
public struct BankQuestion: Hashable, Identifiable, Sendable {
    /// Where it came from. Starter questions ship with the app; generated ones are made later.
    public enum Origin: String, Hashable, Sendable { case starter, generated }

    public let topicID: String
    public let origin: Origin
    public let content: SessionQuestion
    /// A starter question the app no longer ships. It is never shown or counted, but its answers stay.
    public var isRetired: Bool
    public var id: String { content.id }

    /// `nil` unless it can be shown and graded: options `a` to `d`, a key among them, and https sources.
    public init?(topicID: String, origin: Origin, content: SessionQuestion, isRetired: Bool = false) {
        let texts = [topicID, content.id, content.subtopic, content.prompt, content.hint, content.explanation]
            + content.options.map(\.text)
        guard !texts.contains(where: { $0.allSatisfy(\.isWhitespace) }),
            content.options.map(\.id) == SessionScreen.optionIDs, SessionScreen.optionIDs.contains(content.keyID),
            !content.sources.isEmpty, content.sources.allSatisfy({ $0.url.scheme == "https" && $0.url.host() != nil })
        else { return nil }
        (self.topicID, self.origin, self.content, self.isRetired) = (topicID, origin, content, isRetired)
    }
}

/// How long to practice. The raw value is stored, so never change one.
public enum PracticeLength: Int, CaseIterable, Hashable, Sendable {
    case five = 5, fifteen = 15, thirty = 30
    /// Until the student stops.
    case freestyle = 0
}

/// A sitting on one topic, or on the missed questions of every topic. At most one is open at a time.
public struct PracticeSession: Hashable, Identifiable, Sendable {
    /// Stands in for `topicID` in a review across topics. It is stored, so never change it. No syllabus ID has a dot.
    public static let allTopics = "review.all"

    public let id: String
    public let topicID: String
    public let length: PracticeLength
    /// Set once the student chooses to go on after the new questions run out.
    public var isReviewOnly: Bool
    /// Time spent with the session on screen, so breaks do not use it up.
    public var activeMilliseconds: Int
    public let started: StudyMoment
    public var ended: StudyMoment?

    public init(
        id: String, topicID: String, length: PracticeLength, isReviewOnly: Bool = false, activeMilliseconds: Int = 0,
        started: StudyMoment, ended: StudyMoment? = nil
    ) {
        (self.id, self.topicID, self.length, self.isReviewOnly) = (id, topicID, length, isReviewOnly)
        (self.activeMilliseconds, self.started, self.ended) = (activeMilliseconds, started, ended)
    }

    /// Asks the missed questions of every topic, and nothing new.
    public var coversAllTopics: Bool { topicID == Self.allTopics }

    /// `nil` when there is no limit. The question on screen may always be finished.
    public var millisecondsLeft: Int? {
        length == .freestyle ? nil : max(0, length.rawValue * 60_000 - activeMilliseconds)
    }
}

/// One question shown in one session, at most once per session.
public struct QuestionUse: Hashable, Sendable {
    public let sessionID: String
    public let questionID: String
    /// The hint was opened before answering.
    public var wasHinted: Bool
    /// The only answer given. `nil` until then.
    public var optionID: String?
    /// When it was last changed: shown, then hinted, then answered.
    public var used: StudyMoment

    public init(sessionID: String, questionID: String, wasHinted: Bool = false, optionID: String? = nil, used: StudyMoment) {
        (self.sessionID, self.questionID, self.wasHinted) = (sessionID, questionID, wasHinted)
        (self.optionID, self.used) = (optionID, used)
    }

    /// Only seeing a question leaves it unused. Its hint or an answer uses it up.
    var isSpent: Bool { wasHinted || optionID != nil }
}

/// Everything stored about the bank.
public struct BankSnapshot: Hashable, Sendable {
    public var questions: [BankQuestion]
    /// Questions the student said look wrong, and when.
    public var flags: [String: StudyMoment]
    public var sessions: [PracticeSession]
    /// In the order the questions were first shown.
    public var uses: [QuestionUse]
    /// Rows left out of the above because this version cannot read them. They stay in the file, and in backups.
    public var unreadable = 0
    /// Questions by session where that row holds how the question was used. Asking one again there would overwrite the row.
    public var unreadableUses: [String: Set<String>] = [:]

    /// Stands in for the time of a flag whose own cannot be read. The question stays hidden.
    public static let unknownTime = StudyMoment(millisecondsSince1970: 0, timeZoneID: "GMT", localDay: LocalDay("1970-01-01")!)

    public init(
        questions: [BankQuestion] = [], flags: [String: StudyMoment] = [:], sessions: [PracticeSession] = [],
        uses: [QuestionUse] = []
    ) {
        (self.questions, self.flags, self.sessions, self.uses) = (questions, flags, sessions, uses)
    }

    /// Inserts or updates a session, one use and one flag, as `StudyStore.saveSession` does.
    public mutating func save(_ session: PracticeSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)? = nil) {
        if let flag { flags[flag.questionID] = flag.at }
        if let index = sessions.firstIndex(where: { $0.id == session.id }) { sessions[index] = session } else { sessions.append(session) }
        guard let use else { return }
        if let index = uses.firstIndex(where: { ($0.sessionID, $0.questionID) == (use.sessionID, use.questionID) }) {
            uses[index] = use
        } else {
            uses.append(use)
        }
    }
}

/// What to ask next and what the answers show. All of it is derived from the stored record, so hiding a question,
/// bringing it back or relaunching needs no special handling.
public struct QuestionBank: Sendable {
    /// What is left to practice in one topic.
    public struct Standing: Hashable, Sendable {
        public var unused = 0
        /// Missed questions that can come back now.
        public var due = 0
        /// Missed today, so they come back on a later day.
        public var waiting = 0
        public init(unused: Int = 0, due: Int = 0, waiting: Int = 0) {
            (self.unused, self.due, self.waiting) = (unused, due, waiting)
        }
    }

    /// A missed question that comes back, now or on a later day.
    public struct Review: Hashable, Sendable {
        public let question: BankQuestion
        /// The answer or opened hint it comes back for.
        public let missed: QuestionUse
        public let isDue: Bool
    }

    public enum Next: Hashable, Sendable {
        case question(BankQuestion)
        /// No unused question is left, but this many missed ones can come back.
        case offerReview(Int)
        case nothingLeft
    }

    private enum Status { case unused, missed(QuestionUse), done }

    /// Missed questions come first in each batch of this size, up to `reviewsPerBatch`.
    static let batch = 5, reviewsPerBatch = 2

    public let record: BankSnapshot
    /// Neither hidden by the student nor withdrawn.
    public let questions: [BankQuestion]
    private let byID: [String: BankQuestion]
    private let spent: [String: [QuestionUse]]

    public init(_ record: BankSnapshot) {
        self.record = record
        questions = record.questions.filter { !$0.isRetired && record.flags[$0.id] == nil }
        byID = Dictionary(questions.map { ($0.id, $0) }) { first, _ in first }
        spent = Dictionary(grouping: record.uses.filter(\.isSpent), by: \.questionID)
    }

    /// `nil` when it is hidden or withdrawn.
    public func question(_ id: String) -> BankQuestion? { byID[id] }

    /// Hidden questions, the latest first. Withdrawn ones are left out, since they cannot come back.
    public var hidden: [BankQuestion] {
        record.questions.filter { !$0.isRetired && record.flags[$0.id] != nil }
            .sorted { record.flags[$0.id]!.millisecondsSince1970 > record.flags[$1.id]!.millisecondsSince1970 }
    }

    public var openSession: PracticeSession? { record.sessions.last { $0.ended == nil } }

    /// The questions shown in a session, without hidden and withdrawn ones.
    public func uses(in sessionID: String) -> [QuestionUse] {
        record.uses.filter { $0.sessionID == sessionID && byID[$0.questionID] != nil }
    }

    // MARK: Choosing questions

    public func standing(_ topicID: String, at now: StudyMoment) -> Standing { standings(at: now)[topicID] ?? Standing() }

    /// Every topic that has questions, in one pass.
    public func standings(at now: StudyMoment) -> [String: Standing] {
        var standings: [String: Standing] = [:]
        for question in questions {
            var standing = standings[question.topicID] ?? Standing()
            switch status(question) {
            case .unused: standing.unused += 1
            case .missed(let use) where Self.isDue(use.used, at: now): standing.due += 1
            case .missed: standing.waiting += 1
            case .done: break
            }
            standings[question.topicID] = standing
        }
        return standings
    }

    /// Every missed question that is not settled yet, whatever its topic.
    public func reviews(at now: StudyMoment) -> [Review] {
        questions.compactMap { question in
            guard case .missed(let use) = status(question) else { return nil }
            return Review(question: question, missed: use, isDue: Self.isDue(use.used, at: now))
        }
    }

    /// What is left for a session. A review across topics never asks anything new, so it counts only misses.
    private func left(for session: PracticeSession, at now: StudyMoment) -> Standing {
        guard session.coversAllTopics else { return standing(session.topicID, at: now) }
        let reviews = reviews(at: now), due = reviews.count(where: \.isDue)
        return Standing(due: due, waiting: reviews.count - due)
    }

    /// Questions not yet answered right without help, whether they can be asked now or later.
    public var unsettled: [BankQuestion] { questions.filter { if case .done = status($0) { false } else { true } } }
    var unsettledTopics: Set<String> { Set(unsettled.map(\.topicID)) }

    /// Questions used up at such a moment, by an answer or an opened hint.
    public func used(where counts: (StudyMoment) -> Bool) -> Set<String> { Set(record.uses.filter { $0.isSpent && counts($0.used) }.map(\.questionID)) }

    /// Questions answered right without a hint at such a moment, by today's key. One hidden or withdrawn since then still counts.
    public func answeredRight(where counts: (StudyMoment) -> Bool) -> Set<String> {
        let keys = Dictionary(record.questions.map { ($0.id, $0.content.keyID) }) { first, _ in first }
        return Set(record.uses.filter { !$0.wasHinted && $0.optionID != nil && $0.optionID == keys[$0.questionID] && counts($0.used) }.map(\.questionID))
    }

    public func next(in session: PracticeSession, at now: StudyMoment) -> Next {
        // Hiding a question and then undoing it can leave one that was shown and passed over.
        if let passed = uses(in: session.id).first(where: { $0.optionID == nil }) { return .question(byID[passed.questionID]!) }
        let shown = Set(record.uses.filter { $0.sessionID == session.id }.map(\.questionID)).union(record.unreadableUses[session.id] ?? [])
        var unused: [BankQuestion] = [], due: [(question: BankQuestion, missed: Int64)] = []
        for question in questions where (session.coversAllTopics || question.topicID == session.topicID) && !shown.contains(question.id) {
            switch status(question) {
            case .unused: unused.append(question)
            case .missed(let use) where Self.isDue(use.used, at: now): due.append((question, use.used.millisecondsSince1970))
            case .missed, .done: break
            }
        }
        let oldestMiss = due.min { $0.missed < $1.missed }?.question
        if session.isReviewOnly || session.coversAllTopics { return oldestMiss.map(Next.question) ?? .nothingLeft }
        guard let first = unused.first else { return due.isEmpty ? .nothingLeft : .offerReview(due.count) }
        return .question(shown.count % Self.batch < Self.reviewsPerBatch ? oldestMiss ?? first : first)
    }

    /// An answer that was right without help settles a question. Anything else brings it back.
    private func status(_ question: BankQuestion) -> Status {
        guard let last = spent[question.id]?.last else { return .unused }
        return last.optionID == question.content.keyID && !last.wasHinted ? .done : .missed(last)
    }

    /// A negative count means the clock was ahead at the time. Waiting could take months.
    private static func isDue(_ missed: StudyMoment, at now: StudyMoment) -> Bool { now.days(since: missed) != 0 }

    /// Whether this use is the first time the question was answered or its hint opened.
    /// Only then does the answer say something new about the topic.
    public func isNew(_ use: QuestionUse) -> Bool {
        spent[use.questionID]?.first.map { $0.sessionID == use.sessionID } ?? true
    }

    // MARK: Reporting

    /// Computed from the answers alone. Hidden and withdrawn questions are left out.
    public func report(on session: PracticeSession) -> SessionReport {
        let items = record.uses.compactMap { use -> SessionReport.Item? in
            guard use.sessionID == session.id, let optionID = use.optionID, let question = byID[use.questionID] else { return nil }
            let result: SessionReport.Result = optionID != question.content.keyID ? .wrong : use.wasHinted ? .helped : .right
            return SessionReport.Item(question: question, optionID: optionID, result: result, isNew: isNew(use), answered: use.used)
        }
        return SessionReport(
            items: items, onlyHinted: uses(in: session.id).filter { $0.wasHinted && $0.optionID == nil },
            left: left(for: session, at: items.last?.answered ?? session.started))
    }
}

/// How one session went.
public struct SessionReport: Hashable, Sendable {
    public enum Result: Hashable, Sendable { case right, helped, wrong }

    public struct Item: Hashable, Identifiable, Sendable {
        public let question: BankQuestion
        public let optionID: String
        public let result: Result
        /// `false` for a question that came back after a miss.
        public let isNew: Bool
        public let answered: StudyMoment
        public var id: String { question.id }
    }

    public enum NextStep: Hashable, Sendable {
        /// The subtopic missed most, how many questions come back, and the day all of them can.
        case revisit(subtopic: String, comingBack: Int, from: LocalDay)
        /// Everything was right, but some only with a hint.
        case tryWithoutHints(Int, from: LocalDay)
        case moreNewQuestions(Int)
        /// Nothing new is left, but earlier misses are not settled.
        case review(Int)
        case anotherTopic
    }

    /// In the order they were shown.
    public let items: [Item]
    /// Not answered after the hint was opened. These are not results, but they come back like a miss.
    public let onlyHinted: [QuestionUse]
    /// What was left in the topic, or in every topic of a review across them, at the last answer.
    public let left: QuestionBank.Standing

    public var wentWell: [Item] { items.filter { $0.result == .right } }
    public var didNot: [Item] { items.filter { $0.result != .right } }

    /// Right without help, out of all questions seen for the first time. The only fresh evidence.
    public var new: Tally { tally(isNew: true) }
    public var review: Tally { tally(isNew: false) }

    private func tally(isNew: Bool) -> Tally {
        let items = items.filter { $0.isNew == isNew }
        return Tally(correct: items.count { $0.result == .right }, total: items.count)
    }

    public var nextStep: NextStep {
        if let last = didNot.last {
            let day = last.answered.localDay.adding(days: 1)
            let missed = didNot.filter { $0.result == .wrong }.map(\.question.content.subtopic)
            let counts = Dictionary(missed.map { ($0, 1) }, uniquingKeysWith: +)
            // The first one missed wins a tie.
            guard let top = missed.first(where: { counts[$0] == counts.values.max() }) else {
                return .tryWithoutHints(didNot.count, from: day)
            }
            return .revisit(subtopic: top, comingBack: didNot.count, from: day)
        }
        if left.unused > 0 { return .moreNewQuestions(left.unused) }
        return left.due + left.waiting > 0 ? .review(left.due + left.waiting) : .anotherTopic
    }
}
