import Foundation

/// The guided lessons that come with the app, at most one for each broad topic. Loading fails if any of them is broken, so a bad key
/// never reaches a student. `fixtures/check_lessons.py` applies the same rules and more. The format is in curriculum/lessons_guide.md.
public struct GuidedLessons: Sendable {
    /// Item IDs that the two lessons built into the app already use.
    static let taken: Set<String> = ["lesson.gene_expression", "lesson.operons"]

    static let fewestCards = 3

    /// Whether a question is in a guided lesson, not in one of the two built into the app.
    public static func holds(_ itemID: String) -> Bool {
        itemID.hasPrefix("lesson.") && !taken.contains { itemID.hasPrefix($0 + ".") }
    }

    /// In file order.
    public let lessons: [GuidedLesson]

    public func lesson(topicID: String) -> GuidedLesson? { lessons.first { $0.topicID == topicID } }

    /// `files` may be empty. A lesson that still waits for its blind check has to be sound too, but it is left out unless
    /// `includingUnchecked` is set, which only tests and previews should do.
    /// As with the question bank, the app can skip the rules about wording at launch. A test applies them to the real files.
    public init(library: CardLibrary, files: [Data], includingUnchecked: Bool = false, checkingWording: Bool = true) throws {
        let topics = Dictionary(uniqueKeysWithValues: library.syllabus.topics.map { ($0.id, $0) })
        let cardTopics = Dictionary(uniqueKeysWithValues: library.cards.map { ($0.id, $0.topicID) })
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var ids: Set<String> = [], questionIDs: Set<String> = []
        lessons = try files.compactMap { data in
            let file = try decoder.decode(File.self, from: data), id = file.id
            guard file.schemaVersion == 1 else { throw GuidedLessonError.unsupportedVersion }
            guard let status = GuidedLesson.Status(rawValue: file.contentStatus) else { throw GuidedLessonError.badStatus(id) }
            guard let topic = topics[file.topic], topic.parentID == nil, topic.categoryID == file.category else {
                throw GuidedLessonError.badTopic(id)
            }
            guard id == "lesson." + topic.id, !Self.taken.contains(id), ids.insert(id).inserted else { throw GuidedLessonError.badID(id) }
            guard (4...7).contains(file.steps.count), (2...3).contains(file.transfer.count), !file.summary.isEmpty, file.minutes > 0,
                file.steps.contains(where: { $0.kind == .workedExample }), file.steps.contains(where: { $0.kind == .data }),
                file.steps.allSatisfy({ !$0.teach.isEmpty && ($0.kind == .workedExample) == !($0.workedExample ?? []).isEmpty })
            else { throw GuidedLessonError.badShape(id) }
            // A topic with fewer cards than usual has to offer all of them.
            let available = cardTopics.values.count { $0 == topic.id || topics[$0]?.parentID == topic.id }
            guard file.nextCards.count >= min(Self.fewestCards, available), Set(file.nextCards).count == file.nextCards.count,
                file.nextCards.allSatisfy({ card in cardTopics[card].map { $0 == topic.id || topics[$0]?.parentID == topic.id } ?? false })
            else { throw GuidedLessonError.badCard(id) }

            /// Each claim with the pages that back it.
            let claims = try Self.claims(file)
            func sources(_ cited: [String], _ place: String) throws -> [SessionSource] {
                guard !cited.isEmpty, Set(cited).count == cited.count, cited.allSatisfy({ claims[$0] != nil }) else {
                    throw GuidedLessonError.badClaim(place)
                }
                var seen: Set<SessionSource> = []
                return cited.flatMap { claims[$0]! }.filter { seen.insert($0).inserted }
            }
            func question(_ record: File.Question, skill: String, claims cited: [String]) throws -> GuidedLesson.Question {
                guard record.id.hasPrefix(id + "."), questionIDs.insert(record.id).inserted else { throw GuidedLessonError.badID(record.id) }
                guard record.options.keys.sorted() == SessionScreen.optionIDs, record.options[record.key] != nil,
                    Set(record.options.values.map { checkingWording ? StarterQuestions.unpunctuated($0) : $0 }).count == record.options.count
                else { throw GuidedLessonError.badOptions(record.id) }
                guard record.replies.keys.sorted() == SessionScreen.optionIDs else { throw GuidedLessonError.badReplies(record.id) }
                if let table = record.table {
                    guard table.columns.count >= 2, !table.rows.isEmpty, table.rows.allSatisfy({ $0.count == table.columns.count }) else {
                        throw GuidedLessonError.badTable(record.id)
                    }
                }
                if checkingWording {
                    let cells = record.table.map { $0.columns + $0.rows.flatMap { $0 } } ?? []
                    let texts = [record.prompt, record.hint] + [record.scenario].compactMap { $0 } + cells + record.options.values + record.replies.values
                    guard texts.allSatisfy({ SessionScreen.clean($0) == $0 && !SessionScreen.dependsOnOrder($0) }) else {
                        throw GuidedLessonError.badText(record.id)
                    }
                    guard record.replies.allSatisfy({ $1.hasPrefix($0 == record.key ? "Yes." : "Not quite.") }) else {
                        throw GuidedLessonError.badReplies(record.id)
                    }
                }
                return GuidedLesson.Question(
                    item: try ObjectiveItem(
                        id: record.id, skill: skill, format: "choice", optionIDs: SessionScreen.optionIDs, keyID: record.key),
                    scenario: record.scenario, table: record.table, prompt: record.prompt,
                    options: SessionScreen.optionIDs.map { SessionOption(id: $0, text: record.options[$0]!) },
                    hint: record.hint, replies: record.replies, countsTowardStrength: skill != Attempt.guidedStep,
                    sources: try sources(cited, record.id))
            }

            let steps = try file.steps.map { step in
                let question = try question(step.question, skill: Attempt.guidedStep, claims: step.claims)
                guard step.kind != .data || question.scenario != nil || question.table != nil else { throw GuidedLessonError.badShape(id) }
                if let picture = step.picture {
                    guard picture.name.hasPrefix(topic.id + "_"), !picture.alt.isEmpty,
                        !checkingWording || SessionScreen.clean(picture.alt) == picture.alt
                    else { throw GuidedLessonError.badPicture(step.question.id) }
                }
                return GuidedLesson.Step(
                    kind: step.kind, title: step.title, teach: step.teach, workedExample: step.workedExample ?? [], picture: step.picture,
                    question: question)
            }
            let transfer = try file.transfer.map { try question($0.question, skill: "transfer", claims: $0.claims) }
            if checkingWording {
                let texts = [file.title, file.goal, file.mixUp] + file.summary + (file.conventions ?? [])
                    + steps.flatMap { [$0.title] + $0.teach + $0.workedExample }
                guard texts.allSatisfy({ SessionScreen.clean($0) == $0 }) else { throw GuidedLessonError.badText(id) }
            }
            guard status == .checked || includingUnchecked else { return nil }
            return GuidedLesson(
                id: id, topicID: topic.id, status: status, title: file.title, minutes: file.minutes, goal: file.goal, mixUp: file.mixUp,
                conventions: file.conventions ?? [], steps: steps, summary: file.summary, transfer: transfer, nextCardIDs: file.nextCards)
        }
    }

    /// A claim stands on one trusted page, or on one page from each of the supporting sites.
    private static func claims(_ file: File) throws -> [String: [SessionSource]] {
        var sources: [String: SessionSource] = [:]
        for source in file.sources {
            guard sources[source.id] == nil, SessionScreen.clean(source.title) == source.title,
                let url = SourcePolicy.canonical(source.url, on: StarterQuestions.trustedSites + StarterQuestions.supportingSites), !url.path().isEmpty
            else { throw GuidedLessonError.badSource(source.id) }
            sources[source.id] = SessionSource(title: source.title, url: url)
        }
        func isOn(_ sites: [String], _ source: SessionSource) -> Bool { SourcePolicy.canonical(source.url.absoluteString, on: sites) != nil }
        var claims: [String: [SessionSource]] = [:]
        for claim in file.claims {
            let cited = claim.sources.compactMap { sources[$0] }
            guard claims[claim.id] == nil, claim.id.hasPrefix(file.id + ".claim."), SessionScreen.clean(claim.text) == claim.text,
                cited.count == claim.sources.count, Set(cited).count == cited.count,
                cited.contains(where: { isOn(StarterQuestions.trustedSites, $0) })
                    || StarterQuestions.supportingSites.allSatisfy({ site in cited.contains { isOn([site], $0) } })
            else { throw GuidedLessonError.badClaim(claim.id) }
            claims[claim.id] = cited
        }
        return claims
    }

    private struct File: Decodable {
        struct Source: Decodable { let id, title, url: String }
        struct Claim: Decodable {
            let id, text: String
            let sources: [String]
        }
        struct Question: Decodable {
            let id, prompt, key, hint: String
            let scenario: String?
            let table: GuidedLesson.Table?
            let options, replies: [String: String]
        }
        struct Step: Decodable {
            let kind: GuidedLesson.Step.Kind
            let title: String
            let teach, claims: [String]
            let workedExample: [String]?
            let picture: GuidedLesson.Picture?
            let question: Question
        }
        struct Transfer: Decodable {
            let claims: [String]
            let question: Question
        }
        let schemaVersion, minutes: Int
        let contentStatus, id, category, topic, title, goal, mixUp: String
        let conventions: [String]?
        let sources: [Source]
        let claims: [Claim]
        let steps: [Step]
        let summary, nextCards: [String]
        let transfer: [Transfer]
    }
}

/// One topic, taught in short steps that each end with a question.
public struct GuidedLesson: Identifiable, Hashable, Sendable {
    public enum Status: String, Hashable, Sendable {
        case checked = "source-checked", awaitingBlindCheck = "awaiting-blind-check"
    }

    public struct Step: Hashable, Sendable {
        public enum Kind: String, Hashable, Sendable, Decodable { case concept, workedExample = "worked_example", data }
        public let kind: Kind
        public let title: String
        /// Short paragraphs.
        public let teach: [String]
        /// One line for each step of the example. Empty unless `kind` is `workedExample`.
        public let workedExample: [String]
        public let picture: Picture?
        public let question: Question
    }

    /// Drawn by `curriculum/make_pictures.py`.
    public struct Picture: Hashable, Sendable, Decodable {
        /// The image in the app's asset catalog. It has a light and a dark version.
        public let name: String
        /// What the picture shows, for someone who can't see it.
        public let alt: String
        /// Show it only once the step's question has been answered, because it would help with the answer. Otherwise show it above the question.
        public let afterAnswer: Bool
    }

    public struct Table: Hashable, Sendable, Decodable {
        public let columns: [String]
        /// Each has one cell for every column.
        public let rows: [[String]]
    }

    /// Record an answer as `item.grade(…)` in an observation under the lesson's `topicID`, with source `.practice`.
    /// The attempt carries the item's skill, so `TopicStrengths` leaves out the answers to questions that don't count.
    public struct Question: Identifiable, Hashable, Sendable {
        public var id: String { item.id }
        public let item: ObjectiveItem
        /// What to read first, if anything.
        public let scenario: String?
        public let table: Table?
        public let prompt: String
        public let options: [SessionOption]
        public let hint: String
        /// By option ID. A reply to a wrong option never names the right one, so the student can try again.
        public let replies: [String: String]
        /// True after the steps, as in the built-in lessons: without help, and the first time that day. False in a step, where the
        /// text has just taught the answer. That answer is still recorded, and the topic is covered.
        public let countsTowardStrength: Bool
        public let sources: [SessionSource]
    }

    public let id: String
    /// Always a broad topic.
    public let topicID: String
    public let status: Status
    public let title: String
    /// An estimate for reading and answering everything once.
    public let minutes: Int
    public let goal: String
    public let mixUp: String
    /// What a word means here, where books differ.
    public let conventions: [String]
    public let steps: [Step]
    public let summary: [String]
    public let transfer: [Question]
    /// Fact cards to do next, on this topic or a narrower one.
    public let nextCardIDs: [String]

    /// In the order they are asked.
    public var questions: [Question] { steps.map(\.question) + transfer }
}

/// Each case but the first names the lesson, question, claim or source at fault.
public enum GuidedLessonError: Error, Equatable {
    case unsupportedVersion
    case badStatus(String)
    /// Not a broad topic of the lesson's category.
    case badTopic(String)
    /// Used twice, taken by a built-in lesson, or without the right start.
    case badID(String)
    /// Too few or too many steps or transfer questions, no worked example, or no data to read.
    case badShape(String)
    /// Too few, one listed twice, or one that isn't on this topic.
    case badCard(String)
    /// Not exactly `a` to `d`, two that read the same, or a key that is not one of them.
    case badOptions(String)
    /// Not one for every option, or one that starts with the wrong verdict.
    case badReplies(String)
    case badTable(String)
    /// A picture without a description, or with a name that doesn't start with the topic. Names the step's question.
    case badPicture(String)
    /// Blank, oversized, holding a link, or naming an option by its letter.
    case badText(String)
    /// Undefined, repeated, or without enough sources.
    case badClaim(String)
    /// Listed twice, on another site, or a home page.
    case badSource(String)
}
