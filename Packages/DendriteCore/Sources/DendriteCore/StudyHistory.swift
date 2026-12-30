/// What an observation may be used to claim. Whether an answer was right is separate:
/// see `AttemptResponse`.
public enum Evidence: String, Hashable, Sendable {
    case exposure
    case assistedPractice
    /// First answer to this item or card, without help.
    case independentAnswer
    /// Unassisted answer on a later day than the previous encounter.
    case delayedIndependentAnswer
    /// Unassisted answer too soon after the previous encounter to show retention.
    case sameDayRepeat
    case drawingSelfGrade
    /// A skip, or a reveal without an answer.
    case unscored
}

public struct Tally: Hashable, Sendable {
    public var correct = 0
    public var total = 0
    /// `nil` means unknown, not zero.
    public var accuracy: Double? { total == 0 ? nil : Double(correct) / Double(total) }

    public init(correct: Int = 0, total: Int = 0) {
        self.correct = correct
        self.total = total
    }
}

public struct TopicEstimate: Hashable, Sendable {
    public var exposures = 0
    public var independent = Tally()
    public var delayed = Tally()
    public var sameDayRepeats = 0
    public var assisted = 0
    public var unscored = 0
    public var drawingSelfGrades = 0
    public var firstDay: LocalDay
    public var lastDay: LocalDay
}

/// The observation log with corrections applied. Everything here is derived, so building it
/// again after a correction or deletion recomputes every estimate.
public struct StudyHistory: Sendable {
    public struct Entry: Hashable, Sendable {
        public let observation: Observation
        public let evidence: Evidence
    }

    /// Current observations, oldest first.
    public let entries: [Entry]

    /// - Parameters:
    ///   - log: observations in the order they were appended.
    ///   - delayedAfterDays: local days needed since the previous encounter to count as delayed.
    public init(_ log: [Observation], delayedAfterDays: Int = 1) {
        var lastEncounter: [Attempt.Subject: LocalDay] = [:]
        entries = Self.applyingCorrections(log).map { observation in
            let evidence: Evidence
            switch observation.body {
            case .exposure: evidence = .exposure
            case .drawingSelfGrade: evidence = .drawingSelfGrade
            case .retraction: evidence = .unscored  // Removed by applyingCorrections.
            case .attempt(let attempt):
                let day = observation.occurred.localDay
                let previous = lastEncounter[attempt.subject]
                switch attempt.response {
                case .skipped, .revealed: evidence = .unscored
                case .answered(_, _, let assistance) where assistance != .none: evidence = .assistedPractice
                case .answered:
                    if let previous {
                        evidence = day.days(since: previous) >= max(1, delayedAfterDays)
                            ? .delayedIndependentAnswer : .sameDayRepeat
                    } else {
                        evidence = .independentAnswer
                    }
                }
                // A skip shows nothing, so the next answer can still be a first answer.
                if attempt.response != .skipped { lastEncounter[attempt.subject] = day }
            }
            return Entry(observation: observation, evidence: evidence)
        }
    }

    /// The latest appended correction in a chain wins and takes the original's place.
    private static func applyingCorrections(_ log: [Observation]) -> [Observation] {
        var rootOf: [String: String] = [:]
        var roots: [String] = []
        var current: [String: Observation] = [:]
        for observation in log {
            let root = observation.corrects.flatMap { rootOf[$0] } ?? observation.id
            if root == observation.id { roots.append(root) }
            rootOf[observation.id] = root
            current[root] = observation
        }
        return roots.compactMap { current[$0] }
            .filter { $0.body != .retraction }
            .enumerated()
            .sorted {
                ($0.element.occurred.millisecondsSince1970, $0.offset)
                    < ($1.element.occurred.millisecondsSince1970, $1.offset)
            }
            .map(\.element)
    }

    public var reviews: [Review] {
        entries.compactMap { entry in
            guard case .attempt(let attempt) = entry.observation.body, let cardID = attempt.cardID else {
                return nil
            }
            return Review(
                observationID: entry.observation.id, cardID: cardID,
                moment: entry.observation.occurred, response: attempt.response)
        }
    }

    /// Topics with no observations are absent, meaning unknown.
    public var estimates: [String: TopicEstimate] {
        var result: [String: TopicEstimate] = [:]
        for entry in entries {
            let day = entry.observation.occurred.localDay
            var estimate = result[entry.observation.topicID] ?? TopicEstimate(firstDay: day, lastDay: day)
            estimate.firstDay = min(estimate.firstDay, day)
            estimate.lastDay = max(estimate.lastDay, day)
            var correct = 0
            if case .attempt(let attempt) = entry.observation.body, attempt.response.isIndependentSuccess {
                correct = 1
            }
            switch entry.evidence {
            case .exposure: estimate.exposures += 1
            case .assistedPractice: estimate.assisted += 1
            case .independentAnswer:
                estimate.independent.total += 1
                estimate.independent.correct += correct
            case .delayedIndependentAnswer:
                estimate.delayed.total += 1
                estimate.delayed.correct += correct
            case .sameDayRepeat: estimate.sameDayRepeats += 1
            case .drawingSelfGrade: estimate.drawingSelfGrades += 1
            case .unscored: estimate.unscored += 1
            }
            result[entry.observation.topicID] = estimate
        }
        return result
    }
}
