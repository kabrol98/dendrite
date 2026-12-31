import Foundation

/// The exam's four sections, in test order. Raw values match the syllabus.
public enum ExamSection: String, Codable, CaseIterable, Hashable, Sendable {
    case chemPhys = "CP", cars = "CARS", bioBiochem = "BB", psychSoc = "PS"

    /// CARS tests reading, so the syllabus lists no topics for it.
    public var hasTopics: Bool { self != .cars }
}

public enum MistakeReason: String, Codable, CaseIterable, Hashable, Sendable {
    case didNotKnow = "did_not_know", misread, reasoningSlip = "reasoning_slip", ranOutOfTime = "ran_out_of_time"

    /// Whether the miss says something about how well the topic is known. The others are about timing or reading the question,
    /// and could have happened on any topic.
    public var suggestsTopicGap: Bool {
        switch self {
        case .didNotKnow, .reasoningSlip: true
        case .misread, .ranOutOfTime: false
        }
    }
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

    /// One missed question on a syllabus topic. These are misses only: how many questions the exam asked is not known, so they
    /// give no success rate.
    public struct LoggedTopic: Hashable, Sendable, Identifiable {
        /// The mistake's own ID.
        public let id: String
        /// As the student chose it: a broad topic, one of its subtopics, or a topic a later syllabus no longer lists.
        /// To compare broad topics, follow `parentID` in the syllabus and leave out IDs it does not have.
        public let topicID: String
        /// Rank weak topics only by reasons whose `suggestsTopicGap` is true.
        public let reason: MistakeReason
        public let examID: String
        /// When the question was missed. The same for the whole exam, and never after its first mistake was logged,
        /// even if the exam was later moved to a day still to come.
        public let examDay: LocalDay
        /// When it was written down. One exam can be logged over several days, so never count these as separate misses in time:
        /// count exams, or `examDay`.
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

    /// For topic strengths: one entry for each missed question that has a topic, from every exam, in the order they were logged.
    public var loggedTopics: [LoggedTopic] {
        // An exam was taken by the day its first mistake was logged. That day stands in when the saved one is later or cannot be read.
        var days: [String: LocalDay] = [:]
        for mistake in mistakes { days[mistake.examID] = min(days[mistake.examID] ?? mistake.logged.localDay, mistake.logged.localDay) }
        for exam in exams { if let first = days[exam.id] { days[exam.id] = min(first, exam.day) } }
        return mistakes.compactMap { mistake in
            guard let topicID = mistake.topicID, let day = days[mistake.examID] else { return nil }
            return LoggedTopic(
                id: mistake.id, topicID: topicID, reason: mistake.reason, examID: mistake.examID, examDay: day, logged: mistake.logged)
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

/// A setting to save together with another change. `nil` removes it.
public typealias SettingChange = (key: String, value: Data?)

/// A change that comes with a setting saves both or neither, so a saved mistake cannot come back as an unfinished one.
public protocol MistakeStore: Sendable {
    func mistakeLog() throws -> MistakeLog
    /// Inserts or updates a mistake, together with its exam's name and day. The exam and logging time of a saved mistake never change.
    /// `exam` is `nil` for a change to a log whose exam has left the calendar, which keeps the saved name and day.
    /// Throws, saving nothing, if the mistake's exam is neither given nor already logged.
    func saveMistake(_ mistake: ExamMistake, on exam: LoggedExam?, with setting: SettingChange?) throws
    /// Keeps the log's copy of a renamed or moved exam current. Does nothing for an exam without a log.
    func updateLoggedExam(_ exam: LoggedExam) throws
    func deleteMistake(_ id: String, with setting: SettingChange?) throws
    /// Permanently removes one exam's log. Records this version cannot read are kept, since the student has never seen them.
    func deleteMistakes(in examID: String, with setting: SettingChange?) throws
}

extension MistakeStore {
    public func saveMistake(_ mistake: ExamMistake, on exam: LoggedExam?) throws { try saveMistake(mistake, on: exam, with: nil) }
    public func deleteMistake(_ id: String) throws { try deleteMistake(id, with: nil) }
    public func deleteMistakes(in examID: String) throws { try deleteMistakes(in: examID, with: nil) }
}
