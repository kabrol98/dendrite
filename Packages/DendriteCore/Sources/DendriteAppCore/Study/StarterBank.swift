import DendriteCore
import Foundation

/// The topic names, and the questions that ship with the app. There may be no questions yet.
public struct StarterBank: Sendable {
    public let syllabus: Syllabus
    public let questions: [BankQuestion]
    /// Science passages with their own questions. None if a file is broken.
    public var passages: [Passage] = []
    /// Every passage question that ever shipped, by ID. Empty if the file is broken, which costs only goals their right answers to withdrawn ones.
    public var released: [String: ReleasedQuestion] = [:]
    /// What the made-up student got wrong, each with its own question. None if the files are broken.
    public var worked: [WorkedMistake] = []
    /// What she can explain to them. A broken file costs only its own topic.
    public var teach: [TeachTopic] = []
    /// Topics taken out for good. Add one here when its file is deleted.
    var retiredTeachIDs: Set<String> = []
    /// Everything to save in the question bank.
    public var allQuestions: [BankQuestion] { questions + worked.map(\.question) }

    /// `nil` if a file is broken, so that a content mistake cannot lock the student out of everything else.
    /// The package's tests check the same files in full and fail instead.
    public static func standard() -> StarterBank? {
        var bank = questionBank()
        bank?.addShippedPassages()
        bank?.addShippedWorkedMistakes()
        bank?.addShippedTeachTopics()
        return bank
    }

    /// Apart from the questions, so that a broken passage costs only the passages.
    public mutating func addShippedPassages() {
        let files = CurriculumResources.urls(in: "passages")
        passages = (try? Passages(
            syllabus: syllabus, files: files.map { try Data(contentsOf: $0) }, checkingWording: false).passages) ?? []
        released = CurriculumResources.url(forResource: "passages_released", withExtension: "json")
            .flatMap { try? ReleasedQuestion.all(Data(contentsOf: $0)) } ?? [:]
    }

    private static func questionBank() -> StarterBank? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-demo") { return try? arguments.contains("-full-bank") ? fullDemo() : demo() }
        #endif
        return try? bundled()
    }

    public static func bundled() throws -> StarterBank {
        let files = CurriculumResources.urls(in: "questions")
        return try StarterBank(files: files.map { try Data(contentsOf: $0) })
    }

    public init(files: [Data]) throws {
        syllabus = try .bundled()
        questions = try StarterQuestions(syllabus: syllabus, files: files, checkingWording: false).questions
    }

    #if DEBUG
    /// Sums that nobody could mistake for study material, for `-demo` launches and tests. Left out of Release builds.
    public static func demo() throws -> StarterBank {
        try StarterBank(files: [demoFile("1A", ["enzymes": 8, "protein_structure": 3]), demoFile("1B", ["transcription": 2])])
    }

    /// Five sums for every broad topic, the size the real bank aims for: `-demo -full-bank`.
    public static func fullDemo() throws -> StarterBank {
        let topics = try StarterBank(files: []).syllabus.topics.filter { $0.parentID == nil }
        return try StarterBank(files: Dictionary(grouping: topics, by: \.categoryID).sorted { $0.key < $1.key }.map { category, topics in
            try demoFile(category, Dictionary(uniqueKeysWithValues: topics.map { ($0.id, 5) }))
        })
    }

    /// `topics` gives the number of questions for each topic. The right answer to question `n` is `n + 10`.
    public static func demoFile(_ category: String, _ topics: [String: Int]) throws -> Data {
        let questions: [[String: Any]] = topics.sorted { $0.key < $1.key }.flatMap { topic, count in
            (1...count).map { n in
                let key = n % 4
                let options = Dictionary(uniqueKeysWithValues: ["a", "b", "c", "d"].enumerated().map { ($1, "\(n + 10 + $0 - key)") })
                return [
                    "id": "\(category.lowercased()).q.demo_\(topic)_\(n)", "topic": topic,
                    "subtopic": n % 2 == 0 ? "Even sums" : "Odd sums", "prompt": "Demo question for \(topic): what is 10 + \(n)?",
                    "options": options, "key": ["a", "b", "c", "d"][key], "hint": "Start at 10 and count up \(n).",
                    "explanation": "10 + \(n) = \(n + 10). This is a made-up question for testing the app.", "sources": ["demo"],
                ]
            }
        }
        return try JSONSerialization.data(withJSONObject: [
            "schema_version": 1, "content_status": "source-checked", "category": category, "questions": questions,
            "sources": [["id": "demo", "title": "Demo link (OpenStax subjects)", "url": "https://openstax.org/subjects"]],
        ] as [String: Any])
    }
    #endif
}
