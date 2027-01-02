import DendriteCore
import Foundation

/// The lessons on the Tutor screen. The raw value is the setting each one's progress is saved under, so never change it.
public enum Lesson: String, CaseIterable, Sendable {
    case geneExpression = "lesson.gene_expression"
    case operons = "lesson.operons"

    public var title: String {
        switch self {
        case .geneExpression: "Gene regulation"
        case .operons: "Operon control"
        }
    }
    /// What the tutor is told the lesson covers.
    public var subject: String {
        switch self {
        case .geneExpression: title
        case .operons: "bacterial operon control: negative or positive (repressor or activator), and inducible or repressible (what the small molecule does to transcription)"
        }
    }
    /// The syllabus topic it teaches.
    public var topicID: String { StudyModel.lessonTopic }
    /// Shown in lists of lessons.
    public var detail: String { self == .geneExpression ? "2 questions · about 5 min" : "\(steps.count) questions" }
    /// Syllabus topics whose bank questions follow on from the lesson, the closest first.
    public var practiceTopicIDs: [String] {
        switch self {
        case .geneExpression: ["gene_regulation", "translation", "transcription"]
        case .operons: ["gene_regulation"]
        }
    }
    public var steps: [LessonStep] {
        switch self {
        case .geneExpression: [GeneExpressionLesson.question, GeneExpressionLesson.followUp]
        case .operons: OperonLesson.steps
        }
    }
}

/// One question. Its text and answer key are fixed, so it works offline.
public struct LessonStep: Identifiable, Sendable {
    /// `reply` explains why this option is right or wrong.
    public typealias Option = (id: String, text: String, reply: String)
    public let item: ObjectiveItem
    /// What to know before the question. Empty when the lesson sets the scene itself.
    public let scenario: String
    public let prompt: String
    public let options: [Option]
    public let hint: String
    public var id: String { item.id }

    public init(_ id: String, skill: String, key: String, scenario: String = "", prompt: String, options: [Option], hint: String) {
        // The key and options are literals; a test builds every item.
        item = try! ObjectiveItem(id: id, skill: skill, format: "choice", optionIDs: options.map(\.id), keyID: key)
        (self.scenario, self.prompt, self.options, self.hint) = (scenario, prompt, options, hint)
    }

    public func reply(to option: String) -> String { options.first { $0.id == option }?.reply ?? "" }
}

/// The pilot lesson.
public enum GeneExpressionLesson {
    public static let question = step(
        "lesson.gene_expression.abundance", skill: "mechanism", key: "no",
        prompt: "Must they have equal amounts of its protein?",
        options: [("yes", "Yes, the message sets the amount"), ("no", "No, other steps can change it")],
        hint: "Imagine one ribosome reading a message once and another reading it repeatedly.",
        whenRight: "Exactly. Translation rates and protein breakdown both influence how much protein accumulates.",
        whenWrong: "Not quite. The amounts can differ, even with equal messages. Consider how often each message gets read. Translation rates and protein breakdown both influence how much protein accumulates.")
    public static let followUp = step(
        "lesson.gene_expression.turnover", skill: "transfer", key: "rises",
        prompt: "Synthesis stays constant, but degradation slows. What happens to the protein’s steady-state level?",
        options: [("rises", "It rises, then levels off"), ("same", "It stays the same"), ("falls", "It falls")],
        hint: "At steady state, the amount made each minute equals the amount broken down each minute.",
        whenRight: "Yes. With first-order degradation, protein builds up until breakdown again balances synthesis.",
        whenWrong: "Not quite. Less is lost at first, so protein builds up. With first-order degradation, it levels off once breakdown again balances synthesis.")
    public static let connection = "Transcription supplies the messages. Translation determines how quickly proteins are made from them. Protein turnover controls how long they last."

    private static func step(
        _ id: String, skill: String, key: String, prompt: String, options: [(id: String, text: String)], hint: String,
        whenRight: String, whenWrong: String
    ) -> LessonStep {
        LessonStep(id, skill: skill, key: key, prompt: prompt,
                   options: options.map { ($0.id, $0.text, $0.id == key ? whenRight : whenWrong) }, hint: hint)
    }

    public static func opening(_ style: TeachingStyle) -> String {
        switch style {
        case .studyPartner: "Let’s follow the message."
        case .coach: "Your goal is to explain protein levels."
        case .curious: "What happens after transcription?"
        }
    }
}

/// Where the student is in a lesson. Saved after every step.
public struct LessonProgress: Codable, Equatable {
    /// The option chosen last for each item.
    public var answers: [String: String] = [:]
    /// Items where a hint or explanation was opened before a right answer.
    public var hinted: Set<String> = []
    public var showsConnection = false
    public var showsFollowUp = false
    public var conversationID = UUID().uuidString
    public var hasStarted: Bool { !answers.isEmpty || !hinted.isEmpty || showsConnection || showsFollowUp }

    public init(
        answers: [String: String] = [:],
        hinted: Set<String> = [],
        showsConnection: Bool = false,
        showsFollowUp: Bool = false,
        conversationID: String = UUID().uuidString
    ) {
        self.answers = answers
        self.hinted = hinted
        self.showsConnection = showsConnection
        self.showsFollowUp = showsFollowUp
        self.conversationID = conversationID
    }
}
