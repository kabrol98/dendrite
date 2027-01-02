import DendriteCore
import Foundation
import Observation

/// Corrections to the topic map. Each one is checked before it is saved, and the latest can be undone.
@MainActor @Observable
public final class TopicMap {
    public enum Problem: Error, Equatable {
        case emptyName, nameTaken(String), sameTopic, alreadyConnected, notSaved
        public var message: String {
            switch self {
            case .emptyName: "Type a name."
            case .nameTaken(let title): "That name already belongs to \(title). Choose another."
            case .sameTopic: "Choose two different topics."
            case .alreadyConnected: "That connection is already on your map."
            case .notSaved: "That could not be saved, so nothing changed. Check that the iPad has free storage, then try again."
            }
        }
    }

    /// All of these read correctly after one thing or several, whatever the student calls a topic.
    public static let predicates = ["can_control", "can_affect", "can_lead_to", "can_involve", "can_depend_on", "can_relate_to"]

    private struct Change {
        let summary: String
        let before: Curriculum
        let after: Curriculum
    }

    private let study: StudyModel
    private var latest: Change?

    public init(study: StudyModel) { self.study = study }

    /// The short list, then any others already saved.
    public var predicates: [String] {
        study.curriculum.edges.map(\.predicate).reduce(into: Self.predicates) { if !$0.contains($1) { $0.append($1) } }
    }

    /// What the last correction did, while it can still be undone.
    public var undoSummary: String? { latest.flatMap { $0.after == study.curriculum ? $0.summary : nil } }

    public func undo() throws(Problem) {
        guard let latest, undoSummary != nil else { return }
        guard study.saveTopics(latest.before) else { throw .notSaved }
        self.latest = nil
    }

    public static let maximumTitle = 65

    /// The old name stays as an alias, so logging it later still finds this topic.
    public func rename(_ topicID: String, to text: String) throws(Problem) {
        let name = String(text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            .prefix(Self.maximumTitle)).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw .emptyName }
        if let owner = study.topic(named: name), owner.id != topicID { throw .nameTaken(study.title(of: owner.id)) }
        let old = study.title(of: topicID)
        var updated = study.curriculum
        guard name != old, let index = updated.topics.firstIndex(where: { $0.id == topicID }) else { return }
        updated.topics[index].aliases = [name] + updated.topics[index].aliases.filter { $0.localizedCaseInsensitiveCompare(name) != .orderedSame }
        try save(updated, "Renamed \(old) to \(name).")
    }

    /// Adds a connection, or puts it in the place of `old`.
    public func connect(_ edge: TopicEdge, replacing old: TopicEdge? = nil) throws(Problem) {
        guard edge != old else { return }
        guard edge.from != edge.to else { throw .sameTopic }
        guard !study.curriculum.edges.contains(edge) else { throw .alreadyConnected }
        var updated = study.curriculum
        if let old, let index = updated.edges.firstIndex(of: old) { updated.edges[index] = edge } else { updated.edges.append(edge) }
        try save(updated, "\(old == nil ? "Added" : "Changed to"): \(study.sentence(edge)).")
    }

    public func remove(_ edge: TopicEdge) throws(Problem) {
        var updated = study.curriculum
        updated.edges.removeAll { $0 == edge }
        try save(updated, "Removed: \(study.sentence(edge)).")
    }

    private func save(_ updated: Curriculum, _ summary: String) throws(Problem) {
        let before = study.curriculum
        guard study.saveTopics(updated) else { throw .notSaved }
        latest = Change(summary: summary, before: before, after: study.curriculum)
    }
}

/// Reading the map.
extension StudyModel {
    /// Any name the topic has had counts.
    public func topic(named name: String, where fits: (Topic) -> Bool = { _ in true }) -> Topic? {
        Self.topic(named: name, in: curriculum.topics, where: fits)
    }

    public static func topic(named name: String, in topics: [Topic], where fits: (Topic) -> Bool = { _ in true }) -> Topic? {
        topics.first { fits($0) && $0.aliases.contains { $0.localizedCaseInsensitiveCompare(name) == .orderedSame } }
    }

    /// The app's own names lose their capital inside a sentence. The student's words stay as typed, such as "DNA repair".
    public func titleInSentence(_ topicID: String) -> String {
        let title = title(of: topicID)
        return Self.startingCurriculum.topics.contains { $0.aliases.contains(title) } ? title.lowercased() : title
    }

    public static func words(_ predicate: String) -> String { predicate.replacingOccurrences(of: "_", with: " ") }

    /// For example "Gene regulation can control transcription".
    public func sentence(_ edge: TopicEdge) -> String { "\(title(of: edge.from)) \(Self.words(edge.predicate)) \(titleInSentence(edge.to))" }

    /// What was recorded on a topic and when. It says nothing about how well it is known.
    public func record(of topicID: String) -> String {
        var (studied, practiced): (StudyMoment?, StudyMoment?)
        for entry in history.entries where entry.observation.topicID == topicID {
            if entry.observation.body == .exposure { studied = entry.observation.occurred } else { practiced = entry.observation.occurred }
        }
        let parts = [studied.map { "studied \(day($0))" }, practiced.map { "practiced \(day($0))" }].compactMap(\.self)
        return parts.isEmpty ? "nothing logged yet" : parts.joined(separator: ", ")
    }

    private func day(_ moment: StudyMoment) -> String {
        let days = now().days(since: moment)
        return (0...6).contains(days) ? Self.ago(days, today: "today") : moment.localDay.friendly
    }

    public static func ago(_ days: Int, today: String = "earlier today") -> String {
        switch days {
        case 0: today
        case 1: "yesterday"
        default: "\(days) days ago"
        }
    }

    /// Topics no connection touches, with the ones that have been studied first.
    public var unconnectedTopics: [Topic] {
        let connected = Set(curriculum.edges.flatMap { [$0.from, $0.to] })
        let used = Set(history.entries.map(\.observation.topicID))
        // A topic that came with the app is not missing anything until she has used it.
        let shipped = Set(Self.startingCurriculum.topics.map(\.id)).subtracting(used)
        let loose = curriculum.topics.filter { !connected.contains($0.id) && !shipped.contains($0.id) }
        return loose.filter { used.contains($0.id) } + loose.filter { !used.contains($0.id) }
    }

    /// The connections that disappear for good if this lesson is removed, because it is all that keeps its topic.
    public func connectionsLost(removing lesson: StudyObservation) -> [TopicEdge] {
        let id = lesson.topicID
        guard id.hasPrefix("user."), !history.entries.contains(where: { $0.observation.topicID == id && $0.observation.id != lesson.id }) else { return [] }
        return curriculum.edges.filter { $0.from == id || $0.to == id }
    }

    // MARK: What the tutor can use

    /// Every lesson starts from `lessonTopic`, and the tutor's context follows only the connections that leave it.
    public func tutorCanUse(_ edge: TopicEdge) -> Bool { edge.from == Self.lessonTopic && edge.to != Self.lessonTopic }

    public var tutorContext: [ContextItem] {
        ContextSelector().select(startingAt: Self.lessonTopic, curriculum: curriculum, history: history, now: now())
    }

    /// Facts sent with a message, and shown to the student as they are. "Studied" is used for exposure and never means the
    /// student knows it. `TutorModel.instructions` tells the tutor so.
    public var tutorNotes: [String] {
        tutorContext.map { item in
            let title = title(of: item.topicID)
            switch item.reason {
            case .recentExposure(let days): return "\(TutorModel.phrase(days)), studied \(title)"
            case .unresolvedError(let confident): return "Got a question on \(title) wrong" + (confident ? " while feeling sure of it" : "") + ", and hasn’t got it right without help since"
            case .priorAttempt(let evidence, let correct):
                let help = evidence == .assistedPractice ? " with help" : ""
                return "Got a question on \(title) \(correct ? "right" : "wrong")\(help)"
            }
        }
    }
}
