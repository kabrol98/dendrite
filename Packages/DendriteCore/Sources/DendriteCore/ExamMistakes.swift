/// The exam's four sections, in test order. Raw values match the syllabus.
public enum ExamSection: String, CaseIterable, Hashable, Sendable {
    case chemPhys = "CP", cars = "CARS", bioBiochem = "BB", psychSoc = "PS"

    /// CARS tests reading, so the syllabus lists no topics for it.
    public var hasTopics: Bool { self != .cars }
}

public enum MistakeReason: String, CaseIterable, Hashable, Sendable {
    case didNotKnow = "did_not_know", misread, reasoningSlip = "reasoning_slip", ranOutOfTime = "ran_out_of_time"
}

/// One question the student missed on a practice exam. The question itself is copyrighted, so it is never stored.
public struct ExamMistake: Hashable, Sendable, Identifiable {
    public let id: String
    public let examID: String
    public var section: ExamSection
    /// A syllabus ID. `nil` only where the section has no topics.
    public var topicID: String?
    public var reason: MistakeReason
    /// The student's own words. May be empty.
    public var note: String
    public let logged: StudyMoment

    public init(
        id: String, examID: String, section: ExamSection, topicID: String?, reason: MistakeReason, note: String = "", logged: StudyMoment
    ) {
        self.id = id
        self.examID = examID
        self.section = section
        self.topicID = topicID
        self.reason = reason
        self.note = note
        self.logged = logged
    }

    /// A topic is needed exactly where the section has them.
    public var isValid: Bool { section.hasTopics ? topicID?.isEmpty == false : topicID == nil }
}

/// The exam a log belongs to. Kept with the log, so the log still makes sense after the exam leaves the calendar.
public struct LoggedExam: Hashable, Sendable, Identifiable {
    public let id: String
    public var name: String
    public var day: LocalDay

    public init(id: String, name: String, day: LocalDay) {
        self.id = id
        self.name = name
        self.day = day
    }
}

/// Every logged mistake, and what they add up to.
public struct MistakeLog: Hashable, Sendable {
    public struct Count<Value: Hashable & Sendable>: Hashable, Sendable {
        public let value: Value
        public let count: Int
    }

    public struct Summary: Hashable, Sendable {
        public let total: Int
        /// Most often first. Ties keep the order they were logged in.
        public let topics: [Count<String>]
        /// Most often first. Ties keep the order of `MistakeReason`.
        public let reasons: [Count<MistakeReason>]
        /// Mistakes in a section without topics.
        public let withoutTopic: Int
    }

    /// One missed question on a syllabus topic.
    public struct LoggedTopic: Hashable, Sendable {
        public let topicID: String
        public let reason: MistakeReason
        public let examID: String
        /// `nil` if the exam's own record cannot be read.
        public let examDay: LocalDay?
        public let logged: StudyMoment
    }

    public var exams: [LoggedExam] = []
    /// In the order they were logged.
    public var mistakes: [ExamMistake] = []
    /// Records this version cannot read. They are kept but not shown.
    public var unreadable = 0

    public init() {}

    public func mistakes(in examID: String) -> [ExamMistake] { mistakes.filter { $0.examID == examID } }

    public func summary(of examID: String) -> Summary {
        let mistakes = mistakes(in: examID)
        return Summary(
            total: mistakes.count, topics: Self.counts(mistakes.compactMap(\.topicID)),
            reasons: Self.counts(mistakes.map(\.reason).sorted { Self.place($0) < Self.place($1) }),
            withoutTopic: mistakes.count { $0.topicID == nil })
    }

    /// For ranking weak topics: one entry for each missed question, from every exam, in the order they were logged.
    public var loggedTopics: [LoggedTopic] {
        let days = Dictionary(exams.map { ($0.id, $0.day) }) { first, _ in first }
        return mistakes.compactMap { mistake in
            mistake.topicID.map {
                LoggedTopic(topicID: $0, reason: mistake.reason, examID: mistake.examID, examDay: days[mistake.examID], logged: mistake.logged)
            }
        }
    }

    private static func place(_ reason: MistakeReason) -> Int { MistakeReason.allCases.firstIndex(of: reason)! }

    private static func counts<Value>(_ values: [Value]) -> [Count<Value>] {
        var (order, totals) = ([Value](), [Value: Int]())
        for value in values {
            if totals[value] == nil { order.append(value) }
            totals[value, default: 0] += 1
        }
        return order.enumerated().sorted { (-totals[$0.element]!, $0.offset) < (-totals[$1.element]!, $1.offset) }
            .map { Count(value: $0.element, count: totals[$0.element]!) }
    }

    // MARK: Changes, shared by the in-memory store and the app

    public mutating func save(_ mistake: ExamMistake, on exam: LoggedExam?) {
        if let exam, let index = exams.firstIndex(where: { $0.id == exam.id }) { exams[index] = exam } else if let exam { exams.append(exam) }
        if let index = mistakes.firstIndex(where: { $0.id == mistake.id }) { mistakes[index] = mistake } else { mistakes.append(mistake) }
    }

    public mutating func update(_ exam: LoggedExam) {
        if let index = exams.firstIndex(where: { $0.id == exam.id }) { exams[index] = exam }
    }

    public mutating func delete(_ mistakeID: String) {
        guard let examID = mistakes.first(where: { $0.id == mistakeID })?.examID else { return }
        mistakes.removeAll { $0.id == mistakeID }
        if !mistakes.contains(where: { $0.examID == examID }) { exams.removeAll { $0.id == examID } }
    }

    public mutating func deleteAll(in examID: String) {
        mistakes.removeAll { $0.examID == examID }
        exams.removeAll { $0.id == examID }
    }
}

public protocol MistakeStore: Sendable {
    func mistakeLog() throws -> MistakeLog
    /// Inserts or updates a mistake, together with its exam's name and day. The exam and logging time of a saved mistake never change.
    /// `exam` is `nil` for a change to a log whose exam has left the calendar, which keeps the saved name and day.
    func saveMistake(_ mistake: ExamMistake, on exam: LoggedExam?) throws
    /// Keeps the log's copy of a renamed or moved exam current. Does nothing for an exam without a log.
    func updateLoggedExam(_ exam: LoggedExam) throws
    func deleteMistake(_ id: String) throws
    /// Permanently removes one exam's whole log.
    func deleteMistakes(in examID: String) throws
}
