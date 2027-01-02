import Foundation

/// One thing within a topic that a student can get wrong by itself.
public struct StudyIdea: Hashable, Identifiable, Sendable {
    /// The topic and a short name, such as "enzymes.competitive_inhibition".
    public let id: String
    public let topicID: String
    public let name: String
    /// The most common wrong belief about it. Shown to the student and sent to the tutor.
    public let mixUp: String
}

/// The idea that each question and card tests. Loading fails if a tag points nowhere or a question or card has none, so the files
/// have to change together. `fixtures/check_ideas.py` applies the same rules and more. The format is in curriculum/questions.md.
public struct StudyIdeas: Sendable {
    /// In file order, and by topic ID within a file.
    public let ideas: [StudyIdea]
    private let ideaOf: [String: StudyIdea]
    private let questionsOf: [String: [BankQuestion]]

    /// The idea a starter question or a fact card tests. `nil` if its category has no file yet, and for generated and passage questions.
    public func idea(for questionOrCardID: String) -> StudyIdea? { ideaOf[questionOrCardID] }

    /// The starter questions that test an idea, in bank order. Hidden ones are included, since only `QuestionBank` knows them.
    public func questions(for ideaID: String) -> [BankQuestion] { questionsOf[ideaID] ?? [] }

    /// `files` holds at most one file per category, and may be empty. `questions` are the starter questions that ship.
    /// `worked` name their idea themselves, so they have no tags. Those of other categories are passed over.
    public init(library: CardLibrary, questions: [BankQuestion], files: [Data], worked: [WorkedMistake] = []) throws {
        let syllabus = library.syllabus
        let topics = Dictionary(uniqueKeysWithValues: syllabus.topics.map { ($0.id, $0) })
        /// A card can sit under a narrower topic, but ideas belong to the broad one. The syllabus has checked that parents end.
        func broad(_ id: String) -> String {
            var id = id
            while let parent = topics[id]?.parentID { id = parent }
            return id
        }
        let questionTopics = Dictionary(questions.map { ($0.id, $0.topicID) }) { first, _ in first }
        let cardTopics = Dictionary(uniqueKeysWithValues: library.cards.map { ($0.id, broad($0.topicID)) })
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var categories: Set<String> = [], ideas: [StudyIdea] = [], ideaOf: [String: StudyIdea] = [:]
        for data in files {
            let file = try decoder.decode(File.self, from: data)
            guard file.schemaVersion == 1 else { throw StudyIdeaError.unsupportedVersion }
            guard syllabus.categories.contains(where: { $0.id == file.category }), categories.insert(file.category).inserted
            else { throw StudyIdeaError.badCategory(file.category) }
            var known: [String: StudyIdea] = [:]
            for (topic, records) in file.topics.sorted(by: { $0.key < $1.key }) {
                guard let entry = topics[topic], entry.parentID == nil, entry.categoryID == file.category, (3...8).contains(records.count)
                else { throw StudyIdeaError.badTopic(topic) }
                for record in records {
                    let idea = StudyIdea(id: "\(topic).\(record.id)", topicID: topic, name: record.name, mixUp: record.mixUp)
                    guard ![record.id, record.name, record.mixUp].contains(where: { $0.allSatisfy(\.isWhitespace) }), known[idea.id] == nil
                    else { throw StudyIdeaError.badIdea(idea.id) }
                    known[idea.id] = idea
                    ideas.append(idea)
                }
            }
            for (tags, topicOf) in [(file.questions, questionTopics), (file.cards, cardTopics)] {
                for (id, tag) in tags {
                    guard let idea = known[tag], topicOf[id] == idea.topicID else { throw StudyIdeaError.badTag(id) }
                    ideaOf[id] = idea
                }
                let untagged = topicOf.filter { topics[$0.value]?.categoryID == file.category && tags[$0.key] == nil }
                if let id = untagged.keys.min() { throw StudyIdeaError.untagged(id) }
            }
        }
        for mistake in worked { if let idea = ideas.first(where: { $0.id == mistake.ideaID }) { ideaOf[mistake.id] = idea } }
        (self.ideas, self.ideaOf) = (ideas, ideaOf)
        questionsOf = Dictionary(grouping: questions.filter { ideaOf[$0.id] != nil }) { ideaOf[$0.id]!.id }
    }

    private struct File: Decodable {
        struct Idea: Decodable { let id, name, mixUp: String }
        let schemaVersion: Int
        let category: String
        let topics: [String: [Idea]]
        /// Question or card ID to idea ID.
        let questions, cards: [String: String]
    }
}

/// Each case but the first names the category, topic, idea, question or card at fault.
public enum StudyIdeaError: Error, Equatable {
    case unsupportedVersion
    /// Not in the syllabus, or in two files.
    case badCategory(String)
    /// Not a broad topic of the file's category, or without 3 to 8 ideas.
    case badTopic(String)
    /// Listed twice, or with a blank field.
    case badIdea(String)
    /// An unknown question or card, or an idea from another topic.
    case badTag(String)
    case untagged(String)
}
