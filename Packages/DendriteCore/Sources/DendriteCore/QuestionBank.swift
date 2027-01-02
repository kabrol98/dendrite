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
    /// The same for a short check-up. All its questions are saved as shown when it starts, so they stay the same after a relaunch.
    public static let checkUp = "review.checkup"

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

    /// Starts the ID of the new questions that end a session on the student's gaps. It is stored, so never change it.
    static let gapPrefix = "gaps."
    public static func newGapID(_ unique: String) -> String { gapPrefix + unique }
    /// The same for a session from Your week. A version that doesn't know it takes it for an ordinary one.
    static let plannedPrefix = "week."
    public static func newPlannedID(_ unique: String) -> String { plannedPrefix + unique }
    /// The time it was given there has no passage in it, so it asks about none. Those come back in the questions due again.
    var leavesOutPassages: Bool { id.hasPrefix(Self.plannedPrefix) }
    /// Every question answered right the first time in one of these comes back once, a week later.
    var isOnGaps: Bool { id.hasPrefix(Self.gapPrefix) }

    /// Starts the ID of the session that holds the answer to a worked mistake's question. It is stored, so never change it. Such a
    /// session starts when she first saw the question, which can be days before she answered it.
    static let workedPrefix = "worked."
    public static func newWorkedID(_ unique: String) -> String { workedPrefix + unique }
    public static func isWorkedID(_ id: String) -> Bool { id.hasPrefix(workedPrefix) }

    /// Asks about more than one topic: the missed questions of every topic and nothing new, or a check-up.
    public var coversAllTopics: Bool { topicID == Self.allTopics || isCheckUp }
    public var isCheckUp: Bool { topicID == Self.checkUp }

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
    /// When each passage session started, once `including` has added its answers. They are not in `sessions`.
    public var passageSessions: [String: StudyMoment] = [:]
    /// Waiting in a timed section, so never asked in an ordinary session meanwhile.
    public var heldQuestionIDs: Set<String> = []
    /// Asked in any timed section, so never new again. She may have read one without answering it.
    public var timedQuestionIDs: Set<String> = []
    /// Passage questions she used that the app no longer has. They are not in `questions`, so they are never asked and count for no topic,
    /// as with a retired one.
    public var withdrawn: [String: ReleasedQuestion] = [:]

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
        /// Questions that can come back now: missed ones, and right ones due for their check.
        public var due = 0
        /// Missed today, so they come back on a later day.
        public var waiting = 0
        public init(unused: Int = 0, due: Int = 0, waiting: Int = 0) {
            (self.unused, self.due, self.waiting) = (unused, due, waiting)
        }
    }

    /// A question that comes back, now or on a later day.
    public struct Review: Hashable, Sendable {
        public let question: BankQuestion
        /// The answer or opened hint it comes back for.
        public let last: QuestionUse
        /// Answered right the first time, and asked once more to see that it stuck.
        public let isCheck: Bool
        /// 0 when it can be asked now.
        public let daysAway: Int
        /// It would be due, but she went over it today.
        public let isHeld: Bool
        public var isDue: Bool { daysAway == 0 }
    }

    public enum Next: Hashable, Sendable {
        case question(BankQuestion)
        /// No unused question is left, but this many others can come back.
        case offerReview(Int)
        case nothingLeft
    }

    private enum Status { case unused, missed(QuestionUse), check(QuestionUse), done }

    /// In each topic, this many of the questions first answered right come back once, this many days later.
    static let checksPerTopic = 2, daysToCheck = 7

    /// Reviews come first in each batch of this size, up to `reviewsPerBatch`.
    static let batch = 5, reviewsPerBatch = 2

    public let record: BankSnapshot
    /// Neither hidden by the student nor withdrawn.
    public let questions: [BankQuestion]
    /// How many of `questions` each topic has, without those of passages and worked mistakes. A topic without any is missing.
    public let counts: [String: Int]
    private let byID: [String: BankQuestion]
    private let spent: [String: [QuestionUse]]
    /// Questions that come back after a right answer. One that has come back keeps its place, so no other takes it.
    private let checked: Set<String>
    private let discussed: Discussions
    /// Answers given on a day when she had seen the right one already.
    private let afterSeeing: Set<QuestionUse>

    /// A missed question that was `discussed` waits until the day after that, and a right answer before then doesn't settle it.
    public init(_ record: BankSnapshot, discussed: Discussions = Discussions()) {
        (self.record, self.discussed) = (record, discussed)
        questions = record.questions.filter { !$0.isRetired && record.flags[$0.id] == nil }
        counts = questions.reduce(into: [:]) { if $1.passageID == nil, !$1.isFromWorkedMistake { $0[$1.topicID, default: 0] += 1 } }
        byID = Dictionary(questions.map { ($0.id, $0) }) { first, _ in first }
        let given = Dictionary(grouping: record.uses.filter(\.isSpent), by: \.questionID), byID = byID
        // The first answer of a day is the one that counts, since it is shown with its result. This is the rule of `TopicStrengths`.
        func isRepeat(_ index: Int, _ uses: [QuestionUse]) -> Bool { index > 0 && uses[index].used.days(since: uses[index - 1].used) == 0 }
        let afterSeeing = Set(given.values.flatMap { uses in
            uses.enumerated().filter { index, use in
                isRepeat(index, uses) || discussed.last(use.questionID, upTo: use.used).map { use.used.days(since: $0) < 1 } ?? false
            }.map(\.element)
        })
        self.afterSeeing = afterSeeing
        // The first answer uses a question up whatever she had seen.
        let spent = given.mapValues { uses in
            uses.enumerated().filter { index, use in index == 0 || !isRepeat(index, uses) && (!afterSeeing.contains(use) || byID[use.questionID].map { !Self.isRight(use, $0) } ?? true) }.map(\.element)
        }
        self.spent = spent
        // Passage questions come back only when missed.
        let right = questions.filter { $0.passageID == nil }.compactMap { question in spent[question.id]?.first.flatMap { Self.isRight($0, question) ? (question: question, at: $0.used.millisecondsSince1970) : nil } }
        // The ones from a session on her gaps are extra, and take no other question's place.
        let gaps = Set(record.sessions.filter(\.isOnGaps).map(\.id))
        let isExtra = { (id: String) in spent[id]?.first.map { gaps.contains($0.sessionID) } ?? false }
        checked = Set(right.map(\.question.id).filter(isExtra)).union(Dictionary(grouping: right.filter { !isExtra($0.question.id) }, by: \.question.topicID).values.flatMap { right in
            right.sorted { ($0.at, $0.question.id) < ($1.at, $1.question.id) }.prefix(Self.checksPerTopic).map(\.question.id)
        })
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
        for question in questions where !question.isFromWorkedMistake || spent[question.id] != nil {
            var standing = standings[question.topicID] ?? Standing()
            switch status(question) {
            case .unused: standing.unused += 1
            case .missed(let use): if daysAway(use, isCheck: false, at: now) == 0 { standing.due += 1 } else { standing.waiting += 1 }
            // One still to come is not work left over from a miss.
            case .check(let use): if daysAway(use, isCheck: true, at: now) == 0 { standing.due += 1 }
            case .done: break
            }
            standings[question.topicID] = standing
        }
        return standings
    }

    /// Every question that comes back, now or later, whatever its topic.
    public func reviews(at now: StudyMoment) -> [Review] {
        func review(_ question: BankQuestion, _ use: QuestionUse, isCheck: Bool) -> Review {
            let days = daysAway(use, isCheck: isCheck, at: now)
            return Review(question: question, last: use, isCheck: isCheck, daysAway: days, isHeld: days > 0 && Self.daysLeft(isCheck ? Self.daysToCheck : 1, since: use.used, at: now) == 0)
        }
        return questions.compactMap { question in
            switch status(question) {
            case .missed(let use): review(question, use, isCheck: false)
            case .check(let use): review(question, use, isCheck: true)
            case .unused, .done: nil
            }
        }
    }

    /// What is left for a session. A review across topics never asks anything new, so it counts only reviews.
    private func left(for session: PracticeSession, at now: StudyMoment) -> Standing {
        guard session.coversAllTopics else { return standing(session.topicID, at: now) }
        let reviews = reviews(at: now)
        return Standing(due: reviews.count(where: \.isDue), waiting: reviews.count { !$0.isDue && !$0.isCheck })
    }

    /// Questions not yet answered right without help, whether they can be asked now or later.
    public var unsettled: [BankQuestion] { questions.filter { switch status($0) { case .unused, .missed: true; case .check, .done: false } } }
    var unsettledTopics: Set<String> { Set(unsettled.map(\.topicID)) }

    /// Questions never used, which an ordinary session, a tutor session or a check-up may ask. Not those of passages or worked mistakes, nor any that was in a timed section.
    public var unused: [BankQuestion] { questions.filter { if case .unused = status($0) { true } else { false } } }

    /// Questions used up at such a moment, by an answer or an opened hint.
    public func used(where counts: (StudyMoment) -> Bool) -> Set<String> { Set(record.uses.filter { $0.isSpent && counts($0.used) }.map(\.questionID)) }

    /// Questions answered right without a hint at such a moment, and not after seeing the answer that day, by today's key. One hidden or withdrawn since then still counts.
    public func answeredRight(where counts: (StudyMoment) -> Bool) -> Set<String> {
        let keys = Dictionary(record.questions.map { ($0.id, $0.content.keyID) }) { first, _ in first }.merging(record.withdrawn.mapValues(\.key)) { first, _ in first }
        return Set(record.uses.filter { !$0.wasHinted && $0.optionID != nil && $0.optionID == keys[$0.questionID] && !afterSeeing.contains($0) && counts($0.used) }.map(\.questionID))
    }

    public func next(in session: PracticeSession, at now: StudyMoment) -> Next {
        // Hiding a question and then undoing it can leave one that was shown and passed over.
        if let passed = uses(in: session.id).first(where: { $0.optionID == nil }) { return .question(byID[passed.questionID]!) }
        if session.isCheckUp { return .nothingLeft }
        let shown = Set(record.uses.filter { $0.sessionID == session.id }.map(\.questionID)).union(record.unreadableUses[session.id] ?? [])
        var unused: [BankQuestion] = [], due: [(question: BankQuestion, isCheck: Bool, used: Int64)] = []
        for question in questions where (session.coversAllTopics || question.topicID == session.topicID) && !shown.contains(question.id) && !(session.leavesOutPassages && question.passageID != nil) {
            switch status(question) {
            case .unused: unused.append(question)
            case .missed(let use): if daysAway(use, isCheck: false, at: now) == 0 { due.append((question, false, use.used.millisecondsSince1970)) }
            case .check(let use): if daysAway(use, isCheck: true, at: now) == 0 { due.append((question, true, use.used.millisecondsSince1970)) }
            case .done: break
            }
        }
        // Misses before checks, and the oldest first.
        let review = due.min { ($0.isCheck ? 1 : 0, $0.used) < ($1.isCheck ? 1 : 0, $1.used) }?.question
        if session.isReviewOnly || session.coversAllTopics { return review.map(Next.question) ?? .nothingLeft }
        guard let first = unused.first else { return due.isEmpty ? .nothingLeft : .offerReview(due.count) }
        return .question(shown.count % Self.batch < Self.reviewsPerBatch ? review ?? first : first)
    }

    /// An answer that was right without help settles a question, except for the one check of some. Anything else brings it back.
    private func status(_ question: BankQuestion) -> Status {
        if record.heldQuestionIDs.contains(question.id) { return .done }
        // A passage question is new only with the rest of its passage, and a worked mistake's only in its exercise. One can be here unused after it was hidden and brought back.
        guard let uses = spent[question.id], let last = uses.last else { return question.passageID == nil && !question.isFromWorkedMistake && !record.timedQuestionIDs.contains(question.id) ? .unused : .done }
        guard Self.isRight(last, question) else { return .missed(last) }
        return uses.count == 1 && checked.contains(question.id) ? .check(last) : .done
    }

    private static func isRight(_ use: QuestionUse, _ question: BankQuestion) -> Bool { use.optionID == question.content.keyID && !use.wasHinted }

    /// A negative count means the clock was ahead at the time. Waiting could take months, so it can come back now.
    private static func daysLeft(_ wait: Int, since moment: StudyMoment, at now: StudyMoment) -> Int {
        let days = now.days(since: moment)
        return days < 0 ? 0 : max(0, wait - days)
    }

    private func daysAway(_ use: QuestionUse, isCheck: Bool, at now: StudyMoment) -> Int {
        max(Self.daysLeft(isCheck ? Self.daysToCheck : 1, since: use.used, at: now), discussed.last(use.questionID).map { Self.daysLeft(1, since: $0, at: now) } ?? 0)
    }

    /// Whether this use is the first time the question was answered or its hint opened.
    /// Only then does the answer say something new about the topic.
    public func isNew(_ use: QuestionUse) -> Bool {
        spent[use.questionID]?.first.map { $0.sessionID == use.sessionID } ?? true
    }

    // MARK: Reporting

    /// How one answer went, wherever it is shown or shared. `nil` without an answer, and when the question is hidden or withdrawn.
    public func result(of use: QuestionUse) -> SessionReport.Result? {
        guard let optionID = use.optionID, let question = byID[use.questionID] else { return nil }
        return optionID != question.content.keyID ? .wrong : use.wasHinted ? .helped : afterSeeing.contains(use) ? .seen : .right
    }

    /// Whether she had a hint, or had seen the answer that day.
    public func hadHelp(_ use: QuestionUse) -> Bool { use.wasHinted || afterSeeing.contains(use) }

    /// Whether an answer counts at all. A second one on the same day never does, nor a right one she had seen that day.
    public func counts(_ use: QuestionUse) -> Bool { result(of: use).map { $0 != .seen } == true && spent[use.questionID]?.contains(use) == true }

    /// Computed from the answers alone. Hidden and withdrawn questions are left out.
    public func report(on session: PracticeSession) -> SessionReport {
        let items = record.uses.compactMap { use -> SessionReport.Item? in
            guard use.sessionID == session.id, let optionID = use.optionID, let question = byID[use.questionID], let result = result(of: use) else { return nil }
            return SessionReport.Item(question: question, optionID: optionID, result: result, isNew: isNew(use), answered: use.used)
        }
        return SessionReport(
            items: items, onlyHinted: uses(in: session.id).filter { $0.wasHinted && $0.optionID == nil },
            left: left(for: session, at: items.last?.answered ?? session.started), withdrawn: withdrawn(in: session.id))
    }

    /// Answers and opened hints of a session whose question the app no longer has. A hidden one is still there.
    private func withdrawn(in sessionID: String) -> Int {
        let gone = record.uses.filter { $0.sessionID == sessionID && $0.isSpent && byID[$0.questionID] == nil }
        if gone.isEmpty { return 0 }
        let current = Set(record.questions.filter { !$0.isRetired }.map(\.id))
        return gone.count { !current.contains($0.questionID) }
    }

    /// What was due when the day began, by the questions as they are now, without those she went over since.
    public func dueThisMorning(at now: StudyMoment) -> [Review] {
        var before = record
        before.uses.removeAll { now.days(since: $0.used) == 0 }
        return QuestionBank(before, discussed: discussed).reviews(at: now).filter(\.isDue)
    }
}

/// How one session went.
public struct SessionReport: Hashable, Sendable {
    public enum Result: Hashable, Sendable {
        case right, helped, wrong
        /// Right, on a day when she had seen the answer already.
        case seen
    }

    public struct Item: Hashable, Identifiable, Sendable {
        public let question: BankQuestion
        public let optionID: String
        public let result: Result
        /// `false` for a question that came back.
        public let isNew: Bool
        public let answered: StudyMoment
        public var id: String { question.id }
    }

    public enum NextStep: Hashable, Sendable {
        /// The subtopic missed most, how many questions come back, and the day all of them can.
        case revisit(subtopic: String, comingBack: Int, from: LocalDay)
        /// Everything was right, but some only with a hint or after seeing the answer.
        case tryWithoutHints(Int, from: LocalDay)
        case moreNewQuestions(Int)
        /// Nothing new is left, but others come back.
        case review(Int)
        case anotherTopic
    }

    /// In the order they were shown.
    public let items: [Item]
    /// Not answered after the hint was opened. These are not results, but they come back like a miss.
    public let onlyHinted: [QuestionUse]
    /// What was left in the topic, or in every topic of a review across them, at the last answer.
    public let left: QuestionBank.Standing
    /// How many she used that the app no longer has. They are in none of the above.
    public var withdrawn = 0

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
