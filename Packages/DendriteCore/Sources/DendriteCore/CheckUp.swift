/// A short check-up: one question on each of about ten topics that have too few answers for a label. It finds weak spots
/// without covering everything. Its answers count like any others, and by the same rules.
public enum CheckUp {
    public static let length = 10
    /// With fewer topics than this it isn't worth suggesting.
    public static let minimum = 5

    /// No topic twice. The exam sections take turns, and so do the categories in each. Topics closest to a label go first, because
    /// one more answer says the most there. A question she has never used goes before one that is due again.
    /// None belongs to a passage, which takes too long to read for a quick look.
    /// - Parameters:
    ///   - leavingOut: questions to keep for something else, besides the bank's own `heldQuestionIDs`.
    ///   - areas: what reports point at. Within a section, these go first when it is their category's turn, until they have half of the
    ///     questions there will be. Then all others come first. No topic is left out for that while there is room.
    public static func questions(
        _ strengths: TopicStrengths, _ syllabus: Syllabus, _ bank: QuestionBank, at now: StudyMoment, leavingOut reserved: Set<String> = [], areas: ReportAreas = ReportAreas()
    ) -> [BankQuestion] {
        var unused: [String: BankQuestion] = [:], due: [String: BankQuestion] = [:]
        for question in bank.unused where !reserved.contains(question.id) && unused[question.topicID] == nil { unused[question.topicID] = question }
        for review in bank.reviews(at: now) where review.isDue && review.question.passageID == nil && !reserved.contains(review.question.id) && due[review.question.topicID] == nil { due[review.question.topicID] = review.question }

        let section = Dictionary(uniqueKeysWithValues: syllabus.categories.map { ($0.id, $0.section) })
        var sections = Dictionary(grouping: strengths.standings.enumerated().filter { _, standing in
            standing.strength == .notEnough && (unused[standing.id] ?? due[standing.id]) != nil
        }) { section[$0.element.topic.categoryID] ?? "" }.mapValues { topics in
            topics.sorted { (-$0.element.answers.total, $0.offset) < (-$1.element.answers.total, $1.offset) }.map(\.element)
        }
        let names = syllabus.categories.map(\.section).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        var chosen: [BankQuestion] = [], turns: [String: Int] = [:], fromReports = 0
        let mostFromReports = min(length, sections.values.reduce(0) { $0 + $1.count }) / 2
        func rank(_ topic: TopicStrengths.Standing) -> Int? { areas.rank(topic.topic.categoryID) }
        while chosen.count < length, sections.values.contains(where: { !$0.isEmpty }) {
            for name in names where chosen.count < length {
                let needsOthers = fromReports >= mostFromReports && sections.values.joined().contains { rank($0) == nil }
                guard let topics = sections[name], let fewest = topics.filter({ !needsOthers || rank($0) == nil }).map({ turns[$0.topic.categoryID] ?? 0 }).min() else { continue }
                let next = topics.indices.filter { turns[topics[$0].topic.categoryID] ?? 0 == fewest && (!needsOthers || rank(topics[$0]) == nil) }
                let steered = fromReports < mostFromReports ? next.compactMap { index in rank(topics[index]).map { (rank: $0, index: index) } }.min { $0 < $1 } : nil
                let index = steered?.index ?? next[0], topic = topics[index]
                if rank(topic) != nil { fromReports += 1 }
                sections[name]!.remove(at: index)
                turns[topic.topic.categoryID, default: 0] += 1
                chosen.append((unused[topic.id] ?? due[topic.id])!)
            }
        }
        return chosen
    }

    /// One question on each topic without a label in a foundational concept, to find out which of them need work. The categories take
    /// turns, and topics closest to a label go first.
    public static func questions(in area: Int, _ strengths: TopicStrengths, _ bank: QuestionBank, at now: StudyMoment) -> [BankQuestion] {
        var found = Dictionary(bank.reviews(at: now).filter { $0.isDue && $0.question.passageID == nil }.map { ($0.question.topicID, $0.question) }) { first, _ in first }
        found.merge(Dictionary(bank.unused.map { ($0.topicID, $0) }) { first, _ in first }) { $1 }
        let topics = strengths.standings.enumerated().filter { _, standing in standing.strength == .notEnough && found[standing.id] != nil && ReportAreas.number(standing.topic.categoryID) == area }
            .sorted { (-$0.element.answers.total, $0.offset) < (-$1.element.answers.total, $1.offset) }.map(\.element)
        var turns: [String: Int] = [:]
        let inTurn = topics.map { topic in
            defer { turns[topic.topic.categoryID, default: 0] += 1 }
            return (topic: topic, turn: turns[topic.topic.categoryID] ?? 0)
        }
        return inTurn.enumerated().sorted { ($0.element.turn, $0.offset) < ($1.element.turn, $1.offset) }.prefix(length).compactMap { found[$0.element.topic.id] }
    }

    /// The first area from a report with a topic to ask about. `questions` always includes one of its topics.
    public static func area(_ areas: ReportAreas, _ strengths: TopicStrengths, _ bank: QuestionBank, at now: StudyMoment) -> ReportAreas.Area? {
        guard !areas.weakest.isEmpty else { return nil }
        let open = askable(strengths, bank, at: now)
        return strengths.standings.filter { open.contains($0.id) }.compactMap { areas.rank($0.topic.categoryID) }.min().map { areas.weakest[$0] }
    }

    private static func askable(_ strengths: TopicStrengths, _ bank: QuestionBank, at now: StudyMoment) -> Set<String> {
        let due = bank.reviews(at: now).filter { $0.isDue && $0.question.passageID == nil }.map(\.question.topicID)
        return Set(bank.unused.map(\.topicID) + due).intersection(strengths.standings.filter { $0.strength == .notEnough }.map(\.id))
    }

    /// Whether `questions` would find any.
    public static func canAsk(_ strengths: TopicStrengths, _ bank: QuestionBank, at now: StudyMoment) -> Bool {
        let topics = Set(strengths.standings.filter { $0.strength == .notEnough }.map(\.id))
        return bank.unused.contains { topics.contains($0.topicID) }
            || bank.reviews(at: now).contains { $0.isDue && $0.question.passageID == nil && topics.contains($0.question.topicID) }
    }

    /// What the answers say about a topic, by its label. Never by the check-up's one answer alone.
    public enum Verdict: CaseIterable, Sendable { case needsWork, gettingThere, fine, notEnough }

    public struct Result: Identifiable, Sendable {
        public let topic: Syllabus.Entry
        public let isRight: Bool
        public let verdict: Verdict
        /// Every answer that counts, with this one.
        public let answers: Tally
        public var id: String { topic.id }
        /// Answers still missing for a label.
        public var missing: Int { max(0, TopicStrengths.minimumAnswers - answers.total) }
    }

    /// In the order they were asked. `strengths` must include the check-up's own answers.
    public static func results(_ report: SessionReport, _ strengths: TopicStrengths) -> [Result] {
        let standings = Dictionary(uniqueKeysWithValues: strengths.standings.map { ($0.id, $0) })
        return report.items.compactMap { item in
            standings[item.question.topicID].map { Result(topic: $0.topic, isRight: item.result == .right, verdict: verdict($0), answers: $0.answers) }
        }
    }

    static func verdict(_ standing: TopicStrengths.Standing) -> Verdict {
        switch standing.strength {
        case .needsWork: .needsWork
        case .strong, .rightSoFar: .fine
        case .gettingThere: standing.isMostlyRight ? .fine : .gettingThere
        case .notEnough: .notEnough
        }
    }
}
