import Foundation

/// A made-up student's worked answer with one first wrong step, and a new question on the same idea.
public struct WorkedMistake: Hashable, Identifiable, Sendable {
    /// Also the ID of its question, since each has exactly one.
    public let id: String
    public let ideaID: String
    public let problem: String
    public let steps: [String]
    /// Counted from 0, unlike in the file.
    public let wrongStep: Int
    public let why: String
    /// The whole worked answer put right.
    public let fixedSteps: [String]
    /// Kept in the bank like any other question, but new only in its exercise.
    public let question: BankQuestion
    public var topicID: String { question.topicID }

    /// Starts every ID. It is stored with the answers, so never change it.
    static let prefix = "wm."
}

extension BankQuestion {
    /// Belongs to a worked mistake. Nothing else asks it as a new question, or it would be used up before its exercise. Once she has
    /// answered it, it is like any other.
    public var isFromWorkedMistake: Bool { id.hasPrefix(WorkedMistake.prefix) }
}

/// The worked mistakes that ship with the app. Loading fails if any of them is broken. `fixtures/check_worked_mistakes.py` applies the
/// same rules and more. The format is in curriculum/worked-mistakes/README.md.
public struct WorkedMistakes: Sendable {
    /// In file order.
    public let all: [WorkedMistake]

    /// `files` holds one list for each topic, and may be empty.
    public init(syllabus: Syllabus, ideas: [StudyIdea], files: [Data], checkingWording: Bool = true) throws {
        let broad = Set(syllabus.topics.filter { $0.parentID == nil }.map(\.id)), ideas = Dictionary(ideas.map { ($0.id, $0) }) { first, _ in first }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var ids: Set<String> = []
        all = try files.flatMap { try decoder.decode([Record].self, from: $0) }.map { record in
            let id = record.id
            guard id.hasPrefix(WorkedMistake.prefix + record.topic + "."), ids.insert(id).inserted else { throw WorkedMistakeError.badID(id) }
            guard broad.contains(record.topic) else { throw WorkedMistakeError.badTopic(id) }
            guard let idea = ideas[record.idea], idea.topicID == record.topic else { throw WorkedMistakeError.badIdea(id) }
            guard (3...5).contains(record.steps.count), record.steps.indices.contains(record.wrongStep - 1), !record.fixedSteps.isEmpty else { throw WorkedMistakeError.badSteps(id) }
            let question = record.question, texts = [record.problem, record.why, question.prompt, question.explanation] + record.steps + record.fixedSteps + question.options
            guard question.options.count == SessionScreen.optionIDs.count, question.options.indices.contains(question.key), Set(question.options.map(StarterQuestions.unpunctuated)).count == question.options.count
            else { throw WorkedMistakeError.badOptions(id) }
            guard !texts.contains(where: { $0.allSatisfy(\.isWhitespace) }), !checkingWording || texts.allSatisfy({ SessionScreen.clean($0) == $0 && !SessionScreen.dependsOnOrder($0) })
            else { throw WorkedMistakeError.badText(id) }
            let sites = StarterQuestions.trustedSites + StarterQuestions.supportingSites
            let sources = record.sources.compactMap { source in SourcePolicy.canonical(source.url, on: sites).flatMap { $0.path().isEmpty ? nil : SessionSource(title: Self.title($0), url: $0) } }
            guard sources.count == record.sources.count, Set(sources).count == sources.count, record.sources.contains(where: { SourcePolicy.canonical($0.url, on: StarterQuestions.trustedSites) != nil })
            else { throw WorkedMistakeError.badSource(id) }
            let content = SessionQuestion(
                id: id, subtopic: idea.name, prompt: question.prompt, options: zip(SessionScreen.optionIDs, question.options).map { SessionOption(id: $0, text: $1) },
                keyID: SessionScreen.optionIDs[question.key], hint: "A common mix-up here: \(idea.mixUp.prefix(1).lowercased() + idea.mixUp.dropFirst()).", explanation: question.explanation, sources: sources)
            guard let question = BankQuestion(topicID: record.topic, origin: .starter, content: content) else { throw WorkedMistakeError.badText(id) }
            return WorkedMistake(id: id, ideaID: idea.id, problem: record.problem, steps: record.steps, wrongStep: record.wrongStep - 1, why: record.why, fixedSteps: record.fixedSteps, question: question)
        }
    }

    /// The files give a page's address without its title, so it is named after both: "OpenStax: 18 3 alcohols".
    static func title(_ url: URL) -> String {
        let host = url.host() ?? "", sites = [("openstax.org", "OpenStax"), ("ncbi.nlm.nih.gov", "NCBI"), ("aamc.org", "AAMC"), ("libretexts.org", "LibreTexts"), ("wikipedia.org", "Wikipedia")]
        let page = url.lastPathComponent.replacing(/[-_]+/, with: " ").trimmingCharacters(in: .whitespaces)
        return "\(sites.first { host.hasSuffix($0.0) }?.1 ?? host): \(page)"
    }

    private struct Record: Decodable {
        struct Question: Decodable { let prompt, explanation: String; let options: [String]; let key: Int }
        struct Source: Decodable { let url, claim: String }
        let id, topic, idea, problem, why: String
        let steps, fixedSteps: [String]
        /// From 1.
        let wrongStep: Int
        let question: Question
        let sources: [Source]
    }
}

/// Each names the worked mistake at fault.
public enum WorkedMistakeError: Error, Equatable {
    /// Used twice, or without `wm.` and its topic in front.
    case badID(String)
    /// Not a broad topic.
    case badTopic(String)
    /// Unknown, or from another topic.
    case badIdea(String)
    /// Not 3 to 5, no such wrong step, or nothing put right.
    case badSteps(String)
    case badOptions(String)
    case badText(String)
    /// Missing, repeated, on another site, or with no trusted site among them.
    case badSource(String)
}

extension StudyIdea {
    /// The ideas in the tag files alone, for what needs their names before the questions are there. `StudyIdeas` checks the tags.
    public static func named(in files: [Data]) -> [StudyIdea] {
        struct File: Decodable {
            struct Idea: Decodable { let id, name, mixUp: String }
            let topics: [String: [Idea]]
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return files.compactMap { try? decoder.decode(File.self, from: $0) }.flatMap(\.topics).flatMap { topic, ideas in
            ideas.map { StudyIdea(id: "\(topic).\($0.id)", topicID: topic, name: $0.name, mixUp: $0.mixUp) }
        }
    }
}

extension QuestionBank {
    /// Worked mistakes whose question she hasn't answered, hidden or had in an exercise before.
    public func fresh(_ mistakes: [WorkedMistake]) -> [WorkedMistake] {
        // Also where what she did with it can't be read.
        let used = record.unreadableUses.values.reduce(into: Set(record.uses.lazy.filter { $0.questionID.hasPrefix(WorkedMistake.prefix) }.map(\.questionID))) { $0.formUnion($1) }
        return mistakes.filter { question($0.id) != nil && !used.contains($0.id) }
    }
}
