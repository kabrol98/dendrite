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
        let response: AttemptResponse
        switch submission {
        case .skip: response = .skipped
        case .reveal: response = .revealed
        case .answer(let optionID, let assistance):
            guard optionIDs.contains(optionID) else { throw GradingError.unknownOption(optionID) }
            response = .answered(optionID: optionID, isCorrect: optionID == keyID, assistance: assistance)
        }
        return Attempt(
            itemID: id, cardID: cardID, skill: skill, format: format,
            response: response, confidence: confidence)
    }
}

public enum Submission: Hashable, Sendable {
    case answer(String, assistance: Assistance = .none)
    case skip
    case reveal
}

public enum GradingError: Error, Equatable {
    case duplicateOptions
    case keyNotAnOption(String)
    case unknownOption(String)
}
