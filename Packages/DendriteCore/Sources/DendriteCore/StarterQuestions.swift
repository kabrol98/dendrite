import Foundation

/// The questions that ship with the app. Loading fails if any of them is broken, so a bad key never reaches a student.
/// `fixtures/check_questions.py` applies the same rules and a few more. The format is in curriculum/questions.md.
public struct StarterQuestions: Sendable {
    /// These can support a question on their own. The others only back one of them up.
    static let trustedSites = ["openstax.org", "ncbi.nlm.nih.gov", "aamc.org"]
    static let supportingSites = ["libretexts.org", "wikipedia.org"]

    /// In file order.
    public let questions: [BankQuestion]

    /// `files` holds at most one file per category, and may be empty.
    /// The rules about wording take about a second for a full bank, so the app skips them at launch. A test in this package
    /// applies them to the files that ship.
    public init(syllabus: Syllabus, files: [Data], checkingWording: Bool = true) throws {
        let topics = Dictionary(uniqueKeysWithValues: syllabus.topics.map { ($0.id, $0) })
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var categories: Set<String> = [], ids: Set<String> = [], prompts: Set<String> = []
        questions = try files.flatMap { data in
            let file = try decoder.decode(File.self, from: data)
            guard file.schemaVersion == 1 else { throw StarterQuestionError.unsupportedVersion }
            guard file.contentStatus == "source-checked" else { throw StarterQuestionError.notSourceChecked(file.category) }
            guard syllabus.categories.contains(where: { $0.id == file.category }), categories.insert(file.category).inserted
            else { throw StarterQuestionError.badCategory(file.category) }
            let sources = try SourceRecord.checked(file.sources, checkingWording: checkingWording)
            return try file.questions.map { record in
                let id = record.id
                guard id.hasPrefix(file.category.lowercased() + ".q."), ids.insert(id).inserted else {
                    throw StarterQuestionError.badID(id)
                }
                guard let topic = topics[record.topic], topic.parentID == nil, topic.categoryID == file.category else {
                    throw StarterQuestionError.badTopic(id)
                }
                let content = try record.content(sources: sources, checkingWording: checkingWording)
                guard !checkingWording || prompts.insert(SessionScreen.collapsed(record.prompt).lowercased()).inserted else {
                    throw StarterQuestionError.repeatedPrompt(id)
                }
                guard let question = BankQuestion(topicID: record.topic, origin: .starter, content: content) else {
                    throw StarterQuestionError.badText(id)
                }
                return question
            }
        }
    }

    /// Without sentence punctuation. Signs, decimal points and primes stay, because they change the answer.
    static func unpunctuated(_ text: String) -> String {
        SessionScreen.collapsed(text.replacing(/[.,;:?"“”](?!\w)/, with: ""))
    }

    /// "The answer is C", but not "The answer is B cells".
    static func namesLetter(_ text: String) -> Bool {
        text.contains(/\b(?i:(answer|option|choice)s?( is| are|:)) (["“(]?[A-D]|\([a-d])(?=\s*($|[.,;:!?)"”]|because\b|since\b))/)
    }

    private struct File: Decodable {
        let schemaVersion: Int
        let contentStatus, category: String
        let sources: [SourceRecord]
        let questions: [QuestionRecord]
    }
}

/// A source as question and passage files write it.
struct SourceRecord: Decodable {
    let id, title, url: String

    /// The sources of one file by ID. A trusted one can support a question on its own.
    static func checked(_ records: [SourceRecord], checkingWording: Bool) throws -> [String: (source: SessionSource, isTrusted: Bool)] {
        var sources: [String: (source: SessionSource, isTrusted: Bool)] = [:]
        for record in records {
            // A home page or a search supports no particular claim. The path has lost its last slash by now.
            guard sources[record.id] == nil, !checkingWording || SessionScreen.clean(record.title) == record.title,
                let url = SourcePolicy.canonical(record.url, on: StarterQuestions.trustedSites + StarterQuestions.supportingSites), !url.path().isEmpty
            else { throw StarterQuestionError.badSource(record.id) }
            sources[record.id] = (SessionSource(title: record.title, url: url), SourcePolicy.canonical(record.url, on: StarterQuestions.trustedSites) != nil)
        }
        return sources
    }
}

/// A question as question and passage files write it. A passage's has one more field, and both follow the same rules.
struct QuestionRecord: Decodable {
    let id, topic, subtopic, prompt, key, hint, explanation: String
    let options: [String: String]
    let sources: [String]
    /// Only in a passage.
    let needsPassage: Bool?

    /// Checks the options, the key, the sources and, if asked, the wording. The caller checks the ID and the topic.
    func content(sources known: [String: (source: SessionSource, isTrusted: Bool)], checkingWording: Bool) throws -> SessionQuestion {
        guard options.keys.sorted() == SessionScreen.optionIDs, options[key] != nil, Set(options.values).count == options.count
        else { throw StarterQuestionError.badOptions(id) }
        if checkingWording {
            guard Set(options.values.map(StarterQuestions.unpunctuated)).count == options.count else { throw StarterQuestionError.badOptions(id) }
            let texts = [subtopic, prompt, hint, explanation] + options.values
            guard texts.allSatisfy({ SessionScreen.clean($0) == $0 && !SessionScreen.dependsOnOrder($0) }) else {
                throw StarterQuestionError.badText(id)
            }
        }
        let cited = sources.compactMap { known[$0] }
        guard cited.count == sources.count, Set(cited.map(\.source)).count == cited.count, cited.contains(where: \.isTrusted)
        else { throw StarterQuestionError.badSource(id) }
        return SessionQuestion(
            id: id, subtopic: subtopic, prompt: prompt, options: SessionScreen.optionIDs.map { SessionOption(id: $0, text: options[$0]!) },
            keyID: key, hint: hint, explanation: explanation, sources: cited.map(\.source))
    }
}

/// Each case but the first names the category, question or source at fault.
public enum StarterQuestionError: Error, Equatable {
    case unsupportedVersion
    case notSourceChecked(String)
    /// Not in the syllabus, or in two files.
    case badCategory(String)
    /// Used twice, or without its category's prefix.
    case badID(String)
    /// Not a broad topic of the file's category.
    case badTopic(String)
    /// Not exactly `a` to `d`, two that differ only in spaces or punctuation, or a key that is not one of them.
    case badOptions(String)
    /// Blank, oversized, holding a link, or naming an option by its letter.
    case badText(String)
    case repeatedPrompt(String)
    /// Undefined, on another site, a home page, or with no trusted site among them.
    case badSource(String)
}
