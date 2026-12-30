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

    /// Ranks unresolved errors, then other attempts, then recent exposure; newest first in each.
    /// An item contributes one attempt and a topic one exposure. An empty result means the
    /// tutor must not make personal claims.
    public func select(
        startingAt topicID: String, curriculum: Curriculum, history: StudyHistory, now: StudyMoment
    ) -> [ContextItem] {
        var edges: [String: TopicEdge] = [:]
        for edge in curriculum.edges {
            if edge.from == topicID, edges[edge.to] == nil { edges[edge.to] = edge }
            if followsIncomingEdges, edge.to == topicID, edges[edge.from] == nil { edges[edge.from] = edge }
        }
        edges[topicID] = nil

        var attempts: [Attempt.Subject: Candidate] = [:]
        var exposures: [String: Candidate] = [:]
        for entry in history.entries {
            let observation = entry.observation
            let topic = observation.topicID
            guard topic == topicID ? includesStartingTopic : edges[topic] != nil,
                  observation.occurred.millisecondsSince1970 <= now.millisecondsSince1970
            else { continue }

            switch observation.body {
            case .exposure:
                // Travel west can put "now" on an earlier local day than a past event.
                let daysAgo = max(0, now.localDay.days(since: observation.occurred.localDay))
                guard daysAgo <= exposureWindowDays else { continue }
                exposures[topic] = Candidate(observation, .recentExposure(daysAgo: daysAgo), rank: 2)
            case .attempt(let attempt):
                guard case .answered(_, let isCorrect, _) = attempt.response else { continue }
                if attempt.response.isError {
                    attempts[attempt.subject] = Candidate(
                        observation, .unresolvedError(highConfidence: attempt.confidence == .high), rank: 0)
                } else if attempt.response.isIndependentSuccess || attempts[attempt.subject]?.rank != 0 {
                    // An assisted success does not resolve an earlier error.
                    attempts[attempt.subject] = Candidate(
                        observation, .priorAttempt(entry.evidence, isCorrect: isCorrect), rank: 1)
                }
            case .drawingSelfGrade, .retraction: continue
            }
        }

        return (Array(attempts.values) + Array(exposures.values))
            .sorted {
                ($0.rank, -$0.observation.occurred.millisecondsSince1970, $0.observation.id)
                    < ($1.rank, -$1.observation.occurred.millisecondsSince1970, $1.observation.id)
            }
            .prefix(max(0, min(limit, Self.maximumObservations)))
            .map {
                ContextItem(
                    observationID: $0.observation.id, topicID: $0.observation.topicID,
                    reason: $0.reason, edge: edges[$0.observation.topicID])
            }
    }

    private struct Candidate {
        let observation: Observation
        let reason: ContextItem.Reason
        let rank: Int

        init(_ observation: Observation, _ reason: ContextItem.Reason, rank: Int) {
            self.observation = observation
            self.reason = reason
            self.rank = rank
        }
    }
}
