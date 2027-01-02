import DendriteCore
import Foundation

/// The topics a session can be on, in the order the page shows them. Each topic is listed once.
public struct PracticeChoices {
    public typealias Row = PracticeModel.TopicGroup.Row
    public struct Suggestion: Identifiable {
        public let row: Row
        public let reason: String?
        public var id: String { row.id }
    }
    public struct Section: Identifiable {
        public let name: String
        public let groups: [PracticeModel.TopicGroup]
        public var id: String { name }
    }

    public static let maximumSuggestions = 2

    /// Topics with questions that can come back now, the most first.
    public let due: [Row]
    public let suggested: [Suggestion]
    /// Everything else, by exam section and then category.
    public let sections: [Section]
    public let rows: [Row]

    @MainActor public init(_ model: PracticeModel) {
        let groups = model.groups
        rows = groups.flatMap(\.topics)
        due = rows.enumerated().filter { $0.element.standing.due > 0 }
            .sorted { ($1.element.standing.due, $0.offset) < ($0.element.standing.due, $1.offset) }.map(\.element)
        var listed = Set(due.map(\.id)), suggested: [Suggestion] = []
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        for (id, reason) in model.topicSuggestions where suggested.count < Self.maximumSuggestions {
            guard let row = byID[id], row.standing.unused > 0, listed.insert(id).inserted else { continue }
            suggested.append(Suggestion(row: row, reason: reason))
        }
        self.suggested = suggested
        var sections: [Section] = []
        for group in groups {
            let rest = group.topics.filter { !listed.contains($0.id) }
            guard !rest.isEmpty else { continue }
            let group = PracticeModel.TopicGroup(id: group.id, name: group.name, section: group.section, topics: rest)
            if sections.last?.name == group.section {
                sections[sections.count - 1] = Section(name: group.section, groups: sections[sections.count - 1].groups + [group])
            } else {
                sections.append(Section(name: group.section, groups: [group]))
            }
        }
        self.sections = sections
    }

    /// The student's choice or the topic they were sent here for, and otherwise the first with something to do.
    public func selected(_ id: String?) -> Row? {
        rows.first { $0.id == id } ?? due.first ?? suggested.first?.row ?? rows.first { $0.standing.unused > 0 } ?? rows.first
    }
}

extension PracticeModel {
    /// Lately means this many days.
    private static let recentDays = 14

    /// The topic the student was sent here for, then lessons logged lately, then topics practiced lately. A topic can repeat.
    public var topicSuggestions: [(topicID: String, reason: String?)] {
        guard let syllabus = study.starter?.syllabus else { return [] }
        func recent(_ moment: StudyMoment) -> Int? { let days = now.days(since: moment); return (0...Self.recentDays).contains(days) ? days : nil }
        var found: [(topicID: String, reason: String?)] = suggestedTopicID.map { [($0, nil)] } ?? []
        let lessonTopics = TopicStrengths.LessonTopics(syllabus)
        for lesson in study.lessons {
            guard let days = recent(lesson.occurred), let topic = study.curriculum.topics.first(where: { $0.id == lesson.topicID }),
                let id = lessonTopics.broadTopic(of: topic) else { continue }
            found.append((id, "You logged this \(StudyModel.ago(days))"))
        }
        for use in bank.record.uses.reversed() where use.optionID != nil || use.wasHinted {
            guard let days = recent(use.used), let question = bank.question(use.questionID), !found.contains(where: { $0.topicID == question.topicID }) else { continue }
            found.append((question.topicID, "You practiced this \(StudyModel.ago(days))"))
        }
        return found
    }

    /// Topics on the page that match, the best first. The syllabus also lists topics with no questions, so those drop out.
    public func search(_ text: String) -> [TopicGroup.Row] {
        guard let syllabus = study.starter?.syllabus else { return [] }
        let rows = Dictionary(uniqueKeysWithValues: groups.flatMap(\.topics).map { ($0.id, $0) })
        return syllabus.search(text, broadOnly: true).compactMap { rows[$0.id] }
    }
}
