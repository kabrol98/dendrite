import Foundation

extension Syllabus {
    /// The topic itself when it sits directly under a category, otherwise the broad topic above it.
    public func broadTopic(of id: String) -> Entry? {
        var entry = topics.first { $0.id == id }
        while let parent = entry?.parentID { entry = topics.first { $0.id == parent } }
        return entry
    }

    /// The broad topic for a lesson the student logged, by ID or else by any of its names. `nil` when nothing matches.
    public func broadTopic(of id: String, names: [String]) -> Entry? {
        if let entry = broadTopic(of: id) { return entry }
        let names = Set(names.map { SessionScreen.collapsed($0).lowercased() })
        return topics.first { names.contains($0.name.lowercased()) }.flatMap { broadTopic(of: $0.id) }
    }
}

/// Which topics need more questions, the most useful first. The rules are explained in docs/tasks/007-question-top-ups.md.
/// It only decides the order: nothing in it is sent anywhere.
public struct TopUpPlan: Sendable {
    /// Why a topic is on the list, in order of importance.
    public enum Reason: Int, Hashable, Sendable {
        /// A lesson on it was logged lately, so practice on it is coming up.
        case comingUp
        case weak
        case justUsed
        /// The topic after the latest one, in syllabus order.
        case next
    }

    /// Questions to keep in a topic, and the number of unused ones below which it gets more anyway.
    public static let target = 15, low = 5
    public static let batch = SessionLength.five
    static let recentDays = 7
    /// Weak means under this share right, from at least this many first answers.
    static let weakShare = 0.7, weakAnswers = 3

    public let reasons: [String: Reason]
    /// Broad topics with room for a batch.
    public let topicIDs: [String]

    /// `lessons` holds the broad topics of logged lessons.
    public init(bank: QuestionBank, syllabus: Syllabus, lessons: [(topicID: String, at: StudyMoment)], now: StudyMoment) {
        let broad = syllabus.topics.filter { $0.parentID == nil }
        let position = Dictionary(uniqueKeysWithValues: broad.enumerated().map { ($1.id, $0) })
        var reasons: [String: Reason] = [:], latest: [String: Int64] = [:], answers: [String: Tally] = [:]
        func add(_ topicID: String, _ reason: Reason) {
            guard position[topicID] != nil else { return }
            if reason.rawValue < reasons[topicID]?.rawValue ?? .max { reasons[topicID] = reason }
        }
        func note(_ topicID: String, _ moment: StudyMoment, _ reason: Reason) {
            guard position[topicID] != nil, now.days(since: moment) <= Self.recentDays else { return }
            add(topicID, reason)
            latest[topicID] = max(latest[topicID] ?? .min, moment.millisecondsSince1970)
        }
        for lesson in lessons { note(lesson.topicID, lesson.at, .comingUp) }
        for use in bank.record.uses where use.isSpent {
            guard let question = bank.question(use.questionID) else { continue }
            note(question.topicID, use.used, .justUsed)
            guard bank.isNew(use) else { continue }
            answers[question.topicID, default: Tally()].total += 1
            if use.optionID == question.content.keyID, !use.wasHinted { answers[question.topicID]!.correct += 1 }
        }
        for (topicID, tally) in answers where tally.total >= Self.weakAnswers && tally.accuracy! < Self.weakShare { add(topicID, .weak) }
        if let last = latest.max(by: { ($0.value, $0.key) < ($1.value, $1.key) })?.key, let index = position[last],
            broad.indices.contains(index + 1), broad[index + 1].categoryID == broad[index].categoryID {
            add(broad[index + 1].id, .next)
        }

        let held = Dictionary(grouping: bank.questions, by: \.topicID).mapValues(\.count), standings = bank.standings(at: now)
        func unused(_ topicID: String) -> Int { standings[topicID]?.unused ?? 0 }
        self.reasons = reasons
        topicIDs = reasons.keys
            .filter { held[$0, default: 0] <= Self.target - Self.batch.questions || unused($0) < Self.low }
            // A topic about to run out comes first, whatever its reason.
            .sorted { a, b in
                func rank(_ id: String) -> [Int64] {
                    [unused(id) < Self.low ? 0 : 1, Int64(reasons[id]!.rawValue), Int64(unused(id)), -(latest[id] ?? 0), Int64(position[id]!)]
                }
                return rank(a).lexicographicallyPrecedes(rank(b))
            }
    }
}
