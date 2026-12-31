import Foundation

/// A multiple-choice item with a reviewed answer key.
public struct ObjectiveItem: Hashable, Sendable {
    public let id: String
    public let cardID: String?
    public let skill: String
    public let format: String
    public let optionIDs: [String]
    public let keyID: String

    public init(
        id: String, cardID: String? = nil, skill: String, format: String,
        optionIDs: [String], keyID: String
    ) throws {
        guard Set(optionIDs).count == optionIDs.count else { throw GradingError.duplicateOptions }
        guard optionIDs.contains(keyID) else { throw GradingError.keyNotAnOption(keyID) }
        self.id = id
        self.cardID = cardID
        self.skill = skill
        self.format = format
        self.optionIDs = optionIDs
        self.keyID = keyID
    }

    public func grade(_ submission: Submission, confidence: Confidence? = nil) throws -> Attempt {
        let response = try submission.response { optionID in
            guard optionIDs.contains(optionID) else { throw GradingError.unknownOption(optionID) }
            return optionID == keyID
        }
        return Attempt(
            itemID: id, cardID: cardID, skill: skill, format: format,
            response: response, confidence: confidence)
    }
}

/// A typed-answer item with reviewed answers. An answer is correct if it matches any of them,
/// ignoring letter case and surrounding spaces.
public struct TypedItem: Hashable, Sendable {
    public let id: String
    public let cardID: String?
    public let skill: String
    public let format: String
    public let acceptedAnswers: [String]

    public init(
        id: String, cardID: String? = nil, skill: String, format: String, acceptedAnswers: [String]
    ) throws {
        // A blank entry would mark an empty answer correct.
        guard !acceptedAnswers.isEmpty, !acceptedAnswers.map(Self.normalized).contains("") else {
            throw GradingError.missingAcceptedAnswer
        }
        self.id = id
        self.cardID = cardID
        self.skill = skill
        self.format = format
        self.acceptedAnswers = acceptedAnswers
    }

    /// Records the text as typed. Anything that does not match is a wrong answer. `reading` is what the text stands
    /// for when it was misspelled.
    public func grade(_ submission: Submission, reading: String? = nil, confidence: Confidence? = nil) -> Attempt {
        let response = submission.response { text in
            acceptedAnswers.map(Self.normalized).contains(Self.normalized(reading ?? text))
        }
        return Attempt(
            itemID: id, cardID: cardID, skill: skill, format: format,
            response: response, confidence: confidence)
    }

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

public enum Submission: Hashable, Sendable {
    /// An option ID, or the text typed.
    case answer(String, assistance: Assistance = .none)
    case skip
    case reveal

    fileprivate func response(isCorrect: (String) throws -> Bool) rethrows -> AttemptResponse {
        switch self {
        case .skip: .skipped
        case .reveal: .revealed
        case .answer(let answer, let assistance):
            .answered(optionID: answer, isCorrect: try isCorrect(answer), assistance: assistance)
        }
    }
}

public enum GradingError: Error, Equatable {
    case duplicateOptions
    case keyNotAnOption(String)
    case unknownOption(String)
    case missingAcceptedAnswer
}
