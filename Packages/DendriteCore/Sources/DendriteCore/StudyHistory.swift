/// What an observation may be used to claim. Whether an answer was right is separate:
/// see `AttemptResponse`.
public enum Evidence: String, Hashable, Sendable {
    case exposure
    case assistedPractice
    /// First answer to this item or card, without help.
    case independentAnswer
    /// Unassisted answer on a later day (see `StudyMoment.days(since:)`) than the previous encounter.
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
        public let observation: StudyObservation
        public let evidence: Evidence
    }

    /// Current observations by when the study happened, oldest first. Lessons can be backdated.
    public let entries: [Entry]
    /// The same entries in the order they were logged, which a wrong device clock cannot change.
    let logged: [Entry]

    /// - Parameters:
    ///   - log: observations in the order they were appended.
    ///   - delayedAfterDays: local days needed since the previously logged encounter to count as delayed.
    public init(_ log: [StudyObservation], delayedAfterDays: Int = 1) {
        var lastEncounter: [Attempt.Subject: StudyMoment] = [:]
        logged = Self.applyingCorrections(log).map { observation in
            let evidence: Evidence
            switch observation.body {
            case .exposure: evidence = .exposure
            case .drawingSelfGrade: evidence = .drawingSelfGrade
            case .retraction: evidence = .unscored  // Removed by applyingCorrections.
            case .attempt(let attempt):
                let moment = observation.occurred
                let previous = lastEncounter[attempt.subject]
                switch attempt.response {
                case .skipped, .revealed: evidence = .unscored
                case .answered(_, _, let assistance) where assistance != .none: evidence = .assistedPractice
                case .answered:
                    if let previous {
                        evidence = moment.days(since: previous) >= max(1, delayedAfterDays)
                            ? .delayedIndependentAnswer : .sameDayRepeat
                    } else {
                        evidence = .independentAnswer
                    }
                }
                // A skip shows nothing, so the next answer can still be a first answer.
                if attempt.response != .skipped { lastEncounter[attempt.subject] = moment }
            }
            return Entry(observation: observation, evidence: evidence)
        }
        entries = logged.enumerated()
            .sorted {
                ($0.element.observation.occurred.millisecondsSince1970, $0.offset)
                    < ($1.element.observation.occurred.millisecondsSince1970, $1.offset)
            }
            .map(\.element)
    }

    /// The latest appended correction in a chain wins and takes the original's place.
    private static func applyingCorrections(_ log: [StudyObservation]) -> [StudyObservation] {
        var rootOf: [String: String] = [:]
        var roots: [String] = []
        var current: [String: StudyObservation] = [:]
        for observation in log {
            let root = observation.corrects.flatMap { rootOf[$0] } ?? observation.id
            if root == observation.id { roots.append(root) }
            rootOf[observation.id] = root
            current[root] = observation
        }
        return roots.compactMap { current[$0] }.filter { $0.body != .retraction }
    }

    /// Scored cards only, in the order they were logged.
    public var reviews: [Review] {
        logged.compactMap { entry in
            guard case .attempt(let attempt) = entry.observation.body, let cardID = attempt.cardID else {
                return nil
            }
            return Review(
                observationID: entry.observation.id, cardID: cardID,
                moment: entry.observation.occurred, outcome: attempt.response.isIndependentSuccess ? .success : .miss)
        }
    }

    /// Every answer to a card and every rated drawing, in the order they were logged.
    var cardAnswers: [FactReview] {
        logged.compactMap { entry in
            let observation = entry.observation
            switch observation.body {
            case .attempt(let attempt):
                guard let cardID = attempt.cardID else { return nil }
                let response: FactReview.Response = switch attempt.response {
                case .answered(let text, _, _): .typed(text, isRight: attempt.response.isIndependentSuccess)
                case .skipped, .revealed: .shown
                }
                return FactReview(id: observation.id, cardID: cardID, response: response, moment: observation.occurred)
            case .drawingSelfGrade(let itemID, let grade):
                return FactReview(id: observation.id, cardID: itemID, response: .rated(grade), moment: observation.occurred)
            case .exposure, .retraction: return nil
            }
        }
    }

    /// In the order they were logged.
    public var selfRatings: [SelfRating] {
        logged.compactMap { entry in
            guard case .drawingSelfGrade(let itemID, let grade) = entry.observation.body else { return nil }
            return SelfRating(
                observationID: entry.observation.id, itemID: itemID, moment: entry.observation.occurred, grade: grade)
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
