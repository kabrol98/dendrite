public struct ContextItem: Hashable, Sendable {
    public enum Reason: Hashable, Sendable {
        /// Wrong, with no later independent success. High confidence suggests a possible
        /// misconception to verify, not a diagnosis.
        case unresolvedError(highConfidence: Bool)
        case priorAttempt(Evidence, isCorrect: Bool)
        /// Supports "you studied", never "you demonstrated".
        case recentExposure(daysAgo: Int)
    }

    public let observationID: String
    public let topicID: String
    public let reason: Reason
    /// How the topic connects to the starting topic. `nil` for the starting topic itself.
    public let edge: TopicEdge?
}

public struct ContextSelector: Sendable {
    public static let maximumObservations = 3

    /// Capped at `maximumObservations`.
    public var limit = Self.maximumObservations
    public var exposureWindowDays = 14
    public var includesStartingTopic = true
    /// Whether edges pointing at the starting topic also count as neighbours.
    public var followsIncomingEdges = false

    public init() {}

    /// Ranks unresolved errors of any age, then the newest other attempt per topic, then the
    /// newest exposure per topic; newest first in each. Other attempts and exposures must fall
    /// within `exposureWindowDays`. With a limit of 2 or more, one slot is kept for the newest
    /// exposure. Answers in guided lessons stay on the iPad, so they are left out. An empty result means the tutor must not make personal claims.
    public func select(
        startingAt topicID: String, curriculum: Curriculum, history: StudyHistory, now: StudyMoment
    ) -> [ContextItem] {
        var edges: [String: TopicEdge] = [:]
        for edge in curriculum.edges {
            if edge.from == topicID, edges[edge.to] == nil { edges[edge.to] = edge }
            if followsIncomingEdges, edge.to == topicID, edges[edge.from] == nil { edges[edge.from] = edge }
        }
        edges[topicID] = nil

        func isRelevant(_ topic: String) -> Bool {
            topic == topicID ? includesStartingTopic : edges[topic] != nil
        }
        /// `nil` outside the window or in the future.
        func daysAgo(_ observation: StudyObservation) -> Int? {
            guard observation.occurred.millisecondsSince1970 <= now.millisecondsSince1970 else { return nil }
            // Stored days can run backwards after travel west, if the zone is unknown.
            let days = max(0, now.days(since: observation.occurred))
            return days <= exposureWindowDays ? days : nil
        }

        // Attempts follow the log, so a changed clock cannot hide or revive an error.
        var attempts: [Attempt.Subject: Candidate] = [:]
        for (position, entry) in history.logged.enumerated() where isRelevant(entry.observation.topicID) {
            guard case .attempt(let attempt) = entry.observation.body,
                  case .answered(_, let isCorrect, _) = attempt.response, !GuidedLessons.holds(attempt.itemID)
            else { continue }
            if attempt.response.isError {
                attempts[attempt.subject] = Candidate(
                    position: position, observation: entry.observation,
                    reason: .unresolvedError(highConfidence: attempt.confidence == .high), isError: true)
            } else if attempt.response.isIndependentSuccess || attempts[attempt.subject]?.isError != true {
                // An assisted success does not resolve an earlier error.
                attempts[attempt.subject] = Candidate(
                    position: position, observation: entry.observation,
                    reason: .priorAttempt(entry.evidence, isCorrect: isCorrect), isError: false)
            }
        }
        let newestAttempts = attempts.values.sorted { $0.position > $1.position }
        var seenTopics: Set<String> = []
        let resolved = newestAttempts.filter {
            !$0.isError && daysAgo($0.observation) != nil && seenTopics.insert($0.observation.topicID).inserted
        }

        // Lessons can be backdated, so exposures follow the time they occurred.
        var exposures: [String: (observation: StudyObservation, reason: ContextItem.Reason)] = [:]
        for observation in history.entries.map(\.observation)
        where observation.body == .exposure && isRelevant(observation.topicID) {
            guard let days = daysAgo(observation) else { continue }
            exposures[observation.topicID] = (observation, .recentExposure(daysAgo: days))
        }
        let newestExposures = exposures.values.sorted {
            (-$0.observation.occurred.millisecondsSince1970, $0.observation.id)
                < (-$1.observation.occurred.millisecondsSince1970, $1.observation.id)
        }

        let limit = max(0, min(limit, Self.maximumObservations))
        let reserved = limit >= 2 && !newestExposures.isEmpty ? 1 : 0
        let chosen = (newestAttempts.filter(\.isError) + resolved)
            .prefix(limit - reserved).map { ($0.observation, $0.reason) }
        return (chosen + newestExposures.prefix(limit - chosen.count).map { ($0.observation, $0.reason) })
            .map { observation, reason in
                ContextItem(
                    observationID: observation.id, topicID: observation.topicID,
                    reason: reason, edge: edges[observation.topicID])
            }
    }

    private struct Candidate {
        /// Where the attempt stands in the log.
        let position: Int
        let observation: StudyObservation
        let reason: ContextItem.Reason
        let isError: Bool
    }
}
