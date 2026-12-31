import Foundation

/// The questions that ship with the app. Loading fails if any of them is broken, so a bad key never reaches a student.
/// `fixtures/check_questions.py` applies the same rules and a few about wording. The format is in curriculum/questions.md.
public struct StarterQuestions: Sendable {
    /// These can support a question on their own. The others only back one of them up.
    static let trustedSites = ["openstax.org", "ncbi.nlm.nih.gov", "aamc.org"]
    static let supportingSites = ["libretexts.org", "wikipedia.org"]

    /// In file order.
    public let questions: [BankQuestion]

    /// `files` holds at most one file per category, and may be empty.
    public init(syllabus: Syllabus, files: [Data]) throws {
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
            var sources: [String: SessionSource] = [:]
            for source in file.sources {
                guard sources[source.id] == nil, SessionScreen.clean(source.title) == source.title,
                    let url = SourcePolicy.canonical(source.url, on: Self.trustedSites + Self.supportingSites)
                else { throw StarterQuestionError.badSource(source.id) }
                sources[source.id] = SessionSource(title: source.title, url: url)
            }
            return try file.questions.map { record in
                let id = record.id
                guard id.hasPrefix(file.category.lowercased() + ".q."), ids.insert(id).inserted else {
                    throw StarterQuestionError.badID(id)
                }
                guard let topic = topics[record.topic], topic.parentID == nil, topic.categoryID == file.category else {
                    throw StarterQuestionError.badTopic(id)
                }
                guard record.options.keys.sorted() == SessionScreen.optionIDs, record.options[record.key] != nil,
                    Set(record.options.values.map(SessionScreen.collapsed)).count == record.options.count
                else { throw StarterQuestionError.badOptions(id) }
                let texts = [record.subtopic, record.prompt, record.hint, record.explanation] + record.options.values
                guard texts.allSatisfy({ SessionScreen.clean($0) == $0 && !SessionScreen.dependsOnOrder($0) }) else {
                    throw StarterQuestionError.badText(id)
                }
                guard prompts.insert(SessionScreen.collapsed(record.prompt).lowercased()).inserted else {
                    throw StarterQuestionError.repeatedPrompt(id)
                }
                let cited = record.sources.compactMap { sources[$0] }
                guard cited.count == record.sources.count, Set(cited).count == cited.count,
                    cited.contains(where: { SourcePolicy.canonical($0.url.absoluteString, on: Self.trustedSites) != nil })
                else { throw StarterQuestionError.badSource(id) }
                let content = SessionQuestion(
                    id: id, subtopic: record.subtopic, prompt: record.prompt,
                    options: SessionScreen.optionIDs.map { SessionOption(id: $0, text: record.options[$0]!) },
                    keyID: record.key, hint: record.hint, explanation: record.explanation, sources: cited)
                guard let question = BankQuestion(topicID: record.topic, origin: .starter, content: content) else {
                    throw StarterQuestionError.badText(id)
                }
                return question
            }
        }
    }

    private struct File: Decodable {
        struct Source: Decodable { let id, title, url: String }
        struct Question: Decodable {
            let id, topic, subtopic, prompt, key, hint, explanation: String
            let options: [String: String]
            let sources: [String]
        }
        let schemaVersion: Int
        let contentStatus, category: String
        let sources: [Source]
        let questions: [Question]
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
    /// Not exactly `a` to `d`, two that read the same, or a key that is not one of them.
    case badOptions(String)
    /// Blank, oversized, holding a link, or naming an option by its letter.
    case badText(String)
    case repeatedPrompt(String)
    /// Undefined, on another site, or with no trusted site among them.
    case badSource(String)
}
