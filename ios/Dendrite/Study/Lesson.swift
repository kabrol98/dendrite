import DendriteCore
import Foundation

/// The pilot lesson. Its text and answer key are fixed, so it works offline.
enum GeneExpressionLesson {
    struct Step: Identifiable {
        let item: ObjectiveItem
        let prompt: String
        let options: [(id: String, text: String)]
        let hint: String
        let whenRight: String
        let whenWrong: String
        var id: String { item.id }
    }

    static let title = "Gene expression"
    static let question = step(
        "lesson.gene_expression.abundance", skill: "mechanism", key: "no",
        prompt: "Must they have equal amounts of its protein?",
        options: [("yes", "Yes, the message sets the amount"), ("no", "No, other steps can change it")],
        hint: "Imagine one ribosome reading a message once and another reading it repeatedly.",
        whenRight: "Exactly. Translation rates and protein breakdown both influence how much protein accumulates.",
        whenWrong: "Consider how often each message gets read. Translation rates and protein breakdown both influence how much protein accumulates.")
    static let followUp = step(
        "lesson.gene_expression.turnover", skill: "transfer", key: "rises",
        prompt: "Synthesis stays constant, but degradation slows. What happens to the protein’s steady-state level?",
        options: [("rises", "It rises, then levels off"), ("same", "It stays the same"), ("falls", "It falls")],
        hint: "At steady state, the amount made each minute equals the amount broken down each minute.",
        whenRight: "Yes. With first-order degradation, protein builds up until breakdown again balances synthesis.",
        whenWrong: "Not quite. Less is lost at first, so protein builds up. With first-order degradation, it levels off once breakdown again balances synthesis.")
    static let connection = "Transcription supplies the messages. Translation determines how quickly proteins are made from them. Protein turnover controls how long they last."

    private static func step(
        _ id: String, skill: String, key: String, prompt: String, options: [(id: String, text: String)], hint: String,
        whenRight: String, whenWrong: String
    ) -> Step {
        // The key and options are literals above; a test builds both items.
        let item = try! ObjectiveItem(id: id, skill: skill, format: "choice", optionIDs: options.map(\.id), keyID: key)
        return Step(item: item, prompt: prompt, options: options, hint: hint, whenRight: whenRight, whenWrong: whenWrong)
    }

    static func opening(_ style: TeachingStyle) -> String {
        switch style {
        case .studyPartner: "Let’s follow the message."
        case .coach: "Your goal is to explain protein levels."
        case .curious: "What happens after transcription?"
        }
    }
}

/// Where the student is in the lesson. Saved after every step.
struct LessonProgress: Codable, Equatable {
    /// The option chosen last for each item.
    var answers: [String: String] = [:]
    /// Items where a hint or explanation was opened before a right answer.
    var hinted: Set<String> = []
    var showsConnection = false
    var showsFollowUp = false
    var conversationID = UUID().uuidString
    var hasStarted: Bool { !answers.isEmpty || !hinted.isEmpty || showsConnection || showsFollowUp }
}
