import Foundation

/// The MCAT topics, grouped by the exam's content categories.
public struct Syllabus: Sendable {
    public struct Category: Identifiable, Hashable, Sendable {
        /// The exam's own code, such as "1A".
        public let id: String
        public let section: String
        public let name: String
    }

    public struct Entry: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        public let categoryID: String
        /// The broader topic, or `nil` when the topic sits directly under its category.
        public let parentID: String?
        public let disciplines: [String]
        /// Other categories that list the same idea.
        public let alsoIn: [String]
    }

    public let categories: [Category]
    public let topics: [Entry]
    /// The same topics and links in the form the rest of the package uses.
    public let curriculum: Curriculum

    public init(_ data: Data) throws {
        let file = try decoder.decode(SyllabusFile.self, from: data)
        guard file.schemaVersion == 1 else { throw CardLibraryError.unsupportedVersion }
        try requireUnique(file.categories.map(\.id) + file.topics.map(\.id))

        let sections = Set(file.sections.map(\.id))
        let sectionOf = Dictionary(uniqueKeysWithValues: file.categories.map { ($0.id, $0.section) })
        for category in file.categories where !sections.contains(category.section) {
            throw CardLibraryError.unknownSection(category.section)
        }
        let topic = Dictionary(uniqueKeysWithValues: file.topics.map { ($0.id, $0) })
        for record in file.topics {
            guard !isBlank(record.id), !isBlank(record.name) else { throw CardLibraryError.emptyField(record.id) }
            for category in [record.category] + (record.alsoIn ?? []) where sectionOf[category] == nil {
                throw CardLibraryError.unknownCategory(category)
            }
            // Following parents must end at the topic's own category, not in a loop.
            var (parent, steps) = (record.parent, 0)
            while let next = topic[parent], steps < file.topics.count { (parent, steps) = (next.parent, steps + 1) }
            guard parent == record.category else { throw CardLibraryError.badParent(record.id) }
        }
        for edge in file.edges {
            guard edge.count == 3 else { throw CardLibraryError.malformedEdge(edge) }
            for id in [edge[0], edge[2]] where topic[id] == nil { throw CardLibraryError.unknownTopic(id) }
        }

        categories = file.categories.map { Category(id: $0.id, section: $0.section, name: $0.name) }
        topics = file.topics.map {
            Entry(
                id: $0.id, name: $0.name, categoryID: $0.category, parentID: $0.parent == $0.category ? nil : $0.parent,
                disciplines: $0.disciplines, alsoIn: $0.alsoIn ?? [])
        }
        curriculum = Curriculum(
            topics: file.topics.map { Topic(id: $0.id, sectionTags: [sectionOf[$0.category]!]) },
            edges: file.edges.map { TopicEdge(from: $0[0], predicate: $0[1], to: $0[2]) })
    }
}

/// One fact to learn, with the answer and where it was checked.
public struct FactCard: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Has one short answer, so it is graded and scheduled.
        case typed(item: TypedItem, card: ReviewCard)
        /// The student thinks, reveals the answer and rates themselves. It has no review card, so a self-rating cannot
        /// be mistaken for a scored answer.
        case reveal
    }

    public struct Source: Hashable, Sendable {
        public let title: String
        public let url: URL
    }

    public let id: String
    public let topicID: String
    public let categoryID: String
    public let kind: Kind
    public let prompt: String
    public let answer: String
    public let explanation: String
    public let sources: [Source]
    /// One of the facts most worth reviewing daily.
    public let isCore: Bool

    /// `nil` for a card the student rates themselves.
    public var reviewCard: ReviewCard? { if case .typed(_, let card) = kind { card } else { nil } }
    public var typedItem: TypedItem? { if case .typed(let item, _) = kind { item } else { nil } }
}

/// The syllabus and its cards. Loading fails if any card is broken, so a bad answer key never reaches a student.
/// `fixtures/check_cards.py` also checks wording, such as answers given away by the prompt.
public struct CardLibrary: Sendable {
    public static let skill = "fact_recall"

    public let syllabus: Syllabus
    /// In file order.
    public let cards: [FactCard]
    private let byTopic: [String: [FactCard]]
    private let byCategory: [String: [FactCard]]
    private let subtopics: [String: [String]]

    /// `cardFiles` holds one file per category. Categories that have no file yet have no cards.
    public init(syllabus data: Data, cardFiles: [Data]) throws {
        try self.init(syllabus: Syllabus(data), cardFiles: cardFiles)
    }

    public init(syllabus: Syllabus, cardFiles: [Data]) throws {
        let files = try cardFiles.map { try decoder.decode(CardFile.self, from: $0) }
        let categoryOf = Dictionary(uniqueKeysWithValues: syllabus.topics.map { ($0.id, $0.categoryID) })
        let categories = Set(syllabus.categories.map(\.id))

        try requireUnique(files.map(\.category))
        // IDs set aside for cards that need a drawing are taken too.
        try requireUnique(files.flatMap { $0.cards.map(\.id) + $0.drawingsNeeded.map(\.id) })
        cards = try files.flatMap { file in
            guard file.schemaVersion == 1 else { throw CardLibraryError.unsupportedVersion }
            guard categories.contains(file.category) else { throw CardLibraryError.unknownCategory(file.category) }
            try requireUnique(file.sources.map(\.id))
            let sources = try Dictionary(uniqueKeysWithValues: file.sources.map { ($0.id, try $0.checked()) })
            return try file.cards.map { record in
                guard let category = categoryOf[record.topic] else { throw CardLibraryError.unknownTopic(record.topic) }
                guard category == file.category else { throw CardLibraryError.wrongCategory(record.id) }
                return try record.card(categoryID: category, sources: sources)
            }
        }
        self.syllabus = syllabus
        byTopic = Dictionary(grouping: cards, by: \.topicID)
        byCategory = Dictionary(grouping: cards, by: \.categoryID)
        subtopics = Dictionary(grouping: syllabus.topics.filter { $0.parentID != nil }) { $0.parentID! }
            .mapValues { $0.map(\.id) }
    }

    /// Cards for one topic, and for the narrower topics under it unless told otherwise.
    public func cards(topicID: String, includingSubtopics: Bool = true) -> [FactCard] {
        let own = byTopic[topicID] ?? []
        guard includingSubtopics else { return own }
        return own + (subtopics[topicID] ?? []).flatMap { cards(topicID: $0) }
    }

    public func cards(categoryID: String) -> [FactCard] { byCategory[categoryID] ?? [] }
}

public enum CardLibraryError: Error, Equatable {
    case unsupportedVersion
    case duplicateID(String)
    case unknownSection(String)
    case unknownCategory(String)
    case unknownTopic(String)
    case badParent(String)
    case malformedEdge([String])
    case emptyField(String)
    /// The card is in the file of a category its topic does not belong to.
    case wrongCategory(String)
    case badSource(String)
    /// A typed card without usable answers, or a self-rated card with some.
    case badAnswerKey(String)
}

private let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return decoder
}()

private func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

private func requireUnique(_ ids: [String]) throws {
    var seen: Set<String> = []
    for id in ids where !seen.insert(id).inserted { throw CardLibraryError.duplicateID(id) }
}

private struct SyllabusFile: Decodable {
    struct Section: Decodable { let id: String }
    struct Category: Decodable { let id, section, name: String }
    struct Topic: Decodable {
        let id, name, category, parent: String
        let disciplines: [String]
        let alsoIn: [String]?
    }
    let schemaVersion: Int
    let sections: [Section]
    let categories: [Category]
    let topics: [Topic]
    let edges: [[String]]
}

private struct CardFile: Decodable {
    struct Source: Decodable {
        let id, title, url: String

        func checked() throws -> FactCard.Source {
            guard !isBlank(title), let url = URL(string: url), url.scheme == "https", url.host() != nil else {
                throw CardLibraryError.badSource(id)
            }
            return FactCard.Source(title: title, url: url)
        }
    }

    struct Card: Decodable {
        enum Kind: String, Decodable { case typed, reveal }
        let id, topic, prompt, answer, explanation: String
        let kind: Kind
        let acceptedAnswers: [String]?
        let sources: [String]
        /// Files written before this field leave it out, which means not core.
        let core: Bool?

        func card(categoryID: String, sources known: [String: FactCard.Source]) throws -> FactCard {
            guard ![id, prompt, answer, explanation].contains(where: isBlank) else { throw CardLibraryError.emptyField(id) }
            let cited = sources.compactMap { known[$0] }
            guard !cited.isEmpty, cited.count == sources.count else { throw CardLibraryError.badSource(id) }
            return FactCard(
                id: id, topicID: topic, categoryID: categoryID, kind: try cardKind(), prompt: prompt, answer: answer,
                explanation: explanation, sources: cited, isCore: core ?? false)
        }

        private func cardKind() throws -> FactCard.Kind {
            switch (kind, acceptedAnswers) {
            case (.reveal, nil):
                return .reveal
            case (.typed, let accepted?):
                // The answer shown to the student must itself be graded correct.
                guard
                    let item = try? TypedItem(
                        id: id, cardID: id, skill: CardLibrary.skill, format: "typed", acceptedAnswers: accepted),
                    item.grade(.answer(answer)).response.isIndependentSuccess
                else { throw CardLibraryError.badAnswerKey(id) }
                return .typed(
                    item: item, card: ReviewCard(id: id, topicID: topic, direction: .forward, skill: CardLibrary.skill))
            default:
                throw CardLibraryError.badAnswerKey(id)
            }
        }
    }

    struct Drawing: Decodable { let id: String }

    let schemaVersion: Int
    let category: String
    let sources: [Source]
    let cards: [Card]
    let drawingsNeeded: [Drawing]
}
