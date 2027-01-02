import DendriteCore
import Foundation
import Observation

/// The exam's three sections, as Recall and Tutor list them. The raw value is the syllabus's own.
public enum Subject: String, CaseIterable, Identifiable, Sendable {
    case biology = "BB", chemistry = "CP", psychology = "PS"
    public var id: Self { self }
    public var title: String {
        switch self {
        case .biology: "Biology and biochemistry"
        case .chemistry: "Chemistry and physics"
        case .psychology: "Psychology and sociology"
        }
    }
}

/// Every topic there is to recall or ask about, how to find one, and those opened lately.
@MainActor @Observable
public final class TopicCatalog {
    public struct Topic: Identifiable, Hashable, Sendable {
        public let id, name, category: String
        public let subject: Subject
    }
    public struct Found: Identifiable {
        public let topic: Topic
        /// Why it matches, when its name doesn't say so.
        public let reason: String?
        public var id: String { topic.id }
    }
    public struct Category: Identifiable {
        public let id, name: String
        public let topics: [Topic]
    }
    /// A group, molecule or amino acid with its other names, so that searching for one finds its topic.
    private struct Term { let topicID, name: String; let others: [String] }
    /// A name, and its text as `search` compares it.
    private struct Name { let shown, text: String }
    /// Every name `search` compares, by broad topic.
    private struct Names {
        let topics: [String: String]
        /// The narrower topics under each broad one.
        let narrower: [String: [Name]]
        /// Another name for a group shows as it was typed: "benzene ring", not only "arene".
        let terms: [String: [(term: Name, other: Name)]]

        init(topics: [String: Topic], terms: [Term], syllabus: Syllabus?) {
            self.topics = topics.mapValues { plain($0.name) }
            narrower = (syllabus?.topics ?? []).filter { $0.parentID != nil }.reduce(into: [:]) { names, topic in
                if let broad = syllabus?.broadTopic(of: topic.id)?.id { names[broad, default: []].append(Name(shown: topic.name, text: plain(topic.name))) }
            }
            self.terms = Dictionary(grouping: terms, by: \.topicID).mapValues { terms in
                terms.flatMap { term in
                    let name = Name(shown: term.name, text: plain(term.name))
                    return ([term.name] + term.others).map { (term: name, other: Name(shown: $0, text: plain($0))) }
                }
            }
        }
    }

    private let study: StudyModel
    private let practice: PracticeModel
    private let syllabus: Syllabus?
    /// By category, as in the syllabus. Narrower topics are part of these.
    public let topics: [Topic]
    private let byID: [String: Topic]
    private let terms: [Term]
    /// Built ahead by `prepareSearch`, or else by the first search.
    @ObservationIgnored private var names: Names?
    /// Topics opened in Recall or Tutor, the latest first.
    public private(set) var recents: [String]
    private static let recentsKey = "topics.recent"

    public init(study: StudyModel, practice: PracticeModel) {
        (self.study, self.practice) = (study, practice)
        let syllabus = study.starter?.syllabus ?? study.factCards?.syllabus ?? CardLibrary.bundledSyllabus()
        self.syllabus = syllabus
        let categories = Dictionary((syllabus?.categories ?? []).map { ($0.id, $0) }) { first, _ in first }
        topics = (syllabus?.topics ?? []).filter { $0.parentID == nil }.compactMap { topic in
            guard let category = categories[topic.categoryID], let subject = Subject(rawValue: category.section) else { return nil }
            return Topic(id: topic.id, name: topic.name, category: category.name, subject: subject)
        }
        byID = Dictionary(topics.map { ($0.id, $0) }) { first, _ in first }
        terms = study.deck.aminoAcids.map { Term(topicID: AminoAcidDeck.topicID, name: $0.name, others: $0.aliases) }
            + (study.groups?.groups ?? []).map { Term(topicID: FunctionalGroupDeck.topicID, name: $0.name, others: $0.names) }
            + (study.groups?.molecules ?? []).map { Term(topicID: FunctionalGroupDeck.topicID, name: $0.name, others: []) }
        recents = study.load(Self.recentsKey) ?? []
    }

    public func topic(_ id: String) -> Topic? { byID[id] }
    public func topics(in subject: Subject) -> [Topic] { topics.filter { $0.subject == subject } }

    public func categories(in subject: Subject) -> [Category] {
        let topics = Dictionary(grouping: topics(in: subject), by: \.category)
        return (syllabus?.categories ?? []).compactMap { category in
            topics[category.name].map { Category(id: category.id, name: category.name, topics: $0) }
        }
    }

    // MARK: Recent topics

    public func opened(_ id: String) {
        guard byID[id] != nil, recents.first != id else { return }
        recents = [id] + recents.filter { $0 != id }
        study.save(Self.recentsKey, recents)
    }

    /// Opened in Recall or Tutor, the latest first.
    public func recent(_ count: Int) -> [Topic] { Array(recents.compactMap(topic).prefix(count)) }

    /// Recent topics, filled up with the two that have their own exercises and the latest lesson logged.
    public func suggested(_ count: Int, except: String? = nil) -> [Topic] {
        let logged = syllabus.flatMap { syllabus in
            study.lessons.lazy.compactMap { lesson in
                self.study.curriculum.topics.first { $0.id == lesson.topicID }.flatMap(TopicStrengths.LessonTopics(syllabus).broadTopic)
            }.first
        }
        var seen = Set([except].compactMap { $0 })
        let ids = recents + [FunctionalGroupDeck.topicID, AminoAcidDeck.topicID] + [logged].compactMap { $0 }
        return Array(ids.filter { seen.insert($0).inserted }.compactMap(topic).prefix(count))
    }

    /// Until she opens it or answers one of its cards, also in the daily review.
    public func isNew(_ topic: Topic) -> Bool {
        guard topic.id == FunctionalGroupDeck.topicID, !recents.contains(topic.id) else { return false }
        return !study.history.entries.contains { entry in
            guard entry.observation.topicID == topic.id else { return false }
            return switch entry.observation.body { case .attempt, .drawingSelfGrade: true; default: false }
        }
    }

    // MARK: What a topic has

    public func cardCount(_ id: String) -> Int { study.cards.cards(topicID: id).count }

    /// For example "35 groups · 3 exercises".
    public func detail(_ id: String) -> String {
        let cards = study.cards.cards(topicID: id)
        switch id {
        case FunctionalGroupDeck.topicID: return "\(study.groups?.groups.count ?? 0) groups · \(Set(cards.map(\.exercise)).count) exercises"
        case AminoAcidDeck.topicID:
            let facts = cards.count { $0.fact != nil }
            return "\(study.deck.aminoAcids.count) amino acids" + (facts == 0 ? "" : " · \(Self.items(facts, "card"))")
        default: return Self.items(cards.count, "card")
        }
    }

    /// For Tutor's lists, such as "10 questions · 9 cards".
    public func tutorDetail(_ id: String) -> String {
        [practice.bank.counts[id].map { Self.items($0, "question") }, detail(id)].compactMap { $0 }.joined(separator: " · ")
    }

    public nonisolated static func items(_ count: Int, _ name: String) -> String { "\(count) \(name)\(count == 1 ? "" : "s")" }

    // MARK: Search

    /// Ahead of the first search, in the background. Every search in the app shares this syllabus.
    @discardableResult
    public func prepareSearch() -> Task<Void, Never> {
        Task { [weak self, syllabus, byID, terms] in
            let names = await Task.detached(priority: .userInitiated) {
                syllabus?.prepareSearch()
                return Names(topics: byID, terms: terms, syllabus: syllabus)
            }.value
            self?.names = names
        }
    }

    /// Topics called this, then those with a group, molecule or amino acid that is, then the rest the syllabus finds.
    public func search(_ text: String) -> [Found] {
        let typed = Self.plain(text)
        guard !typed.isEmpty, let syllabus else { return [] }
        let names = names ?? Names(topics: byID, terms: terms, syllabus: syllabus)
        self.names = names
        let holders = typed.count < 3 ? [] : [FunctionalGroupDeck.topicID, AminoAcidDeck.topicID].compactMap { id in
            topic(id).flatMap { topic in term(typed, in: names.terms[id] ?? []).map { Found(topic: topic, reason: "Includes \($0.lowercasedFirst)") } }
        }
        let matches = syllabus.matches(text, broadOnly: true)
        let named = matches.filter { $0.strength <= .wordsOfOtherName }, others = matches.filter { $0.strength > .wordsOfOtherName }
        func found(_ matches: [Syllabus.Match]) -> [Found] {
            matches.compactMap { match in
                guard let topic = topic(match.topic.id) else { return nil }
                guard names.topics[topic.id]?.contains(typed) != true else { return Found(topic: topic, reason: nil) }
                return holders.first { $0.id == topic.id }
                    ?? Found(topic: topic, reason: names.narrower[topic.id]?.first { $0.text.contains(typed) }.map { "Includes \($0.shown.lowercasedFirst)" })
            }
        }
        var seen = Set<String>()
        return (found(named) + holders + found(others)).filter { seen.insert($0.id).inserted }
    }

    /// The closest name: exactly this, or else one that has a word starting with it.
    private func term(_ typed: String, in names: [(term: Name, other: Name)]) -> String? {
        let match = names.first { $0.other.text == typed } ?? names.first { (" " + $0.other.text).contains(" " + typed) }
        return match.map { $0.term.text.contains(typed) ? $0.term.shown : $0.other.shown }
    }

    nonisolated private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }
}

extension String {
    /// For use inside a sentence. Abbreviations such as "DNA" and "NADH" keep their capitals.
    public var lowercasedFirst: String {
        guard let second = dropFirst().first, second.isLowercase || second == " " || second == "-" else { return self }
        return prefix(1).lowercased() + dropFirst()
    }
}

extension String {
    /// For the start of a line: "Carboxylic acid".
    public var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

extension AminoAcidDeck.AminoAcid {
    /// The drawing in words, without the name.
    public var spoken: String { "Structure. Side chain: \(sideChain)" }
}

/// The two lessons with their own chat, from before there was a guided lesson on every topic. They are listed beside those.
public enum TopicLessons {
    public static func on(_ topicID: String) -> [Lesson] { Lesson.allCases.filter { $0.topicID == topicID } }
}
