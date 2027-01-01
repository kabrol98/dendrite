import Foundation

/// A whole science section as on the exam, or half of one.
public enum SectionLength: CaseIterable, Hashable, Sendable {
    case full, half

    public var passages: Int { self == .full ? 10 : 5 }
    /// Passages differ in length, so the single questions make up the difference. This is the usual number.
    public var singles: Int { self == .full ? 15 : 8 }
    public var questions: Int { self == .full ? 59 : 30 }
    public var minutes: Int { self == .full ? 95 : 48 }
    public var limitMilliseconds: Int { minutes * 60_000 }
}

/// What is left to make timed sections from in one science section: passages and questions never used anywhere.
public struct SectionPool: Sendable {
    public let passages: [Passage]
    public let questions: [BankQuestion]

    /// Only questions that ship with the app, since those were checked by more than one model.
    public init(_ section: ExamSection, passages: [Passage], record: PassageRecord, bank: QuestionBank, syllabus: Syllabus) {
        self.passages = record.unused(passages, section: section.rawValue).filter { $0.questions.allSatisfy { bank.record.flags[$0.id] == nil } }
        let categories = Set(syllabus.categories.filter { $0.section == section.rawValue }.map(\.id))
        let topics = Set(syllabus.topics.filter { categories.contains($0.categoryID) }.map(\.id))
        // One that was only shown may still be on screen in an open study session.
        let used = bank.record.unreadableUses.values.reduce(into: record.usedQuestionIDs.union(bank.record.uses.map(\.questionID))) { $0.formUnion($1) }
        questions = bank.questions.filter { $0.origin == .starter && $0.passageID == nil && topics.contains($0.topicID) && !used.contains($0.id) }
    }

    /// How many more sections of this length can be made.
    public func left(_ length: SectionLength) -> Int {
        let counts = passages.map(\.questions.count).sorted(by: >)
        guard counts.count >= length.passages, length.questions - counts.prefix(length.passages).reduce(0, +) <= questions.count else { return 0 }
        return max(1, min(counts.count / length.passages, questions.count / length.singles))
    }

    /// The question IDs of a new section, in the order to ask them, or `nil` if not enough is left. Each passage's questions stay
    /// together, with groups of single questions in between, on as many topics as possible. The total is always exact.
    public func section(_ length: SectionLength, using random: inout some RandomNumberGenerator) -> [String]? {
        guard let chosen = passages(length, using: &random) else { return nil }
        let singles = singles(length.questions - chosen.reduce(0) { $0 + $1.questions.count }, using: &random)
        let groups = length == .full ? 4 : 2
        var ids: [String] = [], asked = 0, group = 1
        for (index, passage) in chosen.enumerated() {
            ids += passage.questions.map(\.id)
            guard (index + 1) * groups >= group * chosen.count else { continue }
            let end = singles.count * group / groups
            ids += singles[asked..<end]
            (asked, group) = (end, group + 1)
        }
        return ids
    }

    /// Any whose number of questions is the average for what is left, so that later sections have a fair share of short and long
    /// passages. The passages that ship average 43 to 48 questions for ten, close to the exam's 44.
    private func passages(_ length: SectionLength, using random: inout some RandomNumberGenerator) -> [Passage]? {
        let pool = passages.shuffled(using: &random), count = length.passages
        guard pool.count >= count else { return nil }
        let goal = Int((Double(pool.reduce(0) { $0 + $1.questions.count } * count) / Double(pool.count)).rounded())
        // For each number of passages, one choice of them for every total they can reach.
        var reached: [[Int: [Int]]] = [[0: []]] + Array(repeating: [:], count: count)
        for (index, passage) in pool.enumerated() {
            for taken in stride(from: min(index, count - 1), through: 0, by: -1) {
                for (total, chosen) in reached[taken] where reached[taken + 1][total + passage.questions.count] == nil {
                    reached[taken + 1][total + passage.questions.count] = chosen + [index]
                }
            }
        }
        let fitting = reached[count].filter { (0...questions.count).contains(length.questions - $0.key) }
        return fitting.min { (abs($0.key - goal), $0.key) < (abs($1.key - goal), $1.key) }?.value.map { pool[$0] }
    }

    private func singles(_ count: Int, using random: inout some RandomNumberGenerator) -> [String] {
        // Sorted first, because a dictionary has no order of its own.
        var topics = Dictionary(grouping: questions, by: \.topicID).sorted { $0.key < $1.key }.map { $0.value.map(\.id).shuffled(using: &random) }.shuffled(using: &random)
        var ids: [String] = []
        while ids.count < count, !topics.isEmpty {
            for index in topics.indices where ids.count < count { ids.append(topics[index].removeLast()) }
            topics.removeAll(where: \.isEmpty)
        }
        return ids
    }
}

/// What the iPad's clocks say at one instant.
public struct ClockReading: Codable, Hashable, Sendable {
    /// Changes each time the iPad restarts.
    public let boot: String
    /// Seconds since then, also while it sleeps. Changing the date, time or time zone doesn't touch it.
    public let uptime: Double
    /// The date and time, in milliseconds since 1970.
    public let wall: Int64

    public init(boot: String, uptime: Double, wall: Int64) { (self.boot, self.uptime, self.wall) = (boot, uptime, wall) }

    public static func current(at now: StudyMoment) -> ClockReading {
        var size = 0, boot = ""
        if sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 {
            var bytes = [UInt8](repeating: 0, count: size)
            if sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0) == 0 { boot = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self) }
        }
        return ClockReading(boot: boot, uptime: Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9, wall: now.millisecondsSince1970)
    }
}

/// A clock that keeps running while the app is closed. It is saved with the time used so far.
public struct SectionClock: Codable, Hashable, Sendable {
    public let reading: ClockReading
    /// Milliseconds used when it was read.
    public let elapsed: Int

    public init(_ reading: ClockReading, elapsed: Int) { (self.reading, self.elapsed) = (reading, elapsed) }

    /// Only after a restart, or on another iPad, does this rely on the date. One set back since then adds nothing.
    public func elapsed(at now: ClockReading) -> Int {
        let isSameBoot = now.boot == reading.boot && now.uptime >= reading.uptime
        let passed = isSameBoot ? (now.uptime - reading.uptime) * 1000 : Double(max(0, now.wall.subtractingReportingOverflow(reading.wall).partialValue))
        // A damaged file could hold any number.
        return elapsed + Int(min(max(passed, 0), 1e12))
    }
}

/// What is kept for one question of a timed section, besides its answer.
public struct PassageMark: Hashable, Sendable {
    public let sessionID: String
    public let questionID: String
    /// How long it was on screen.
    public var milliseconds: Int
    /// To look at again before the section ends.
    public var isFlagged: Bool
    /// Why it was missed, in the student's own view.
    public var reason: MistakeReason?

    public init(sessionID: String, questionID: String, milliseconds: Int = 0, isFlagged: Bool = false, reason: MistakeReason? = nil) {
        (self.sessionID, self.questionID, self.milliseconds, self.isFlagged, self.reason) = (sessionID, questionID, milliseconds, isFlagged, reason)
    }
}
