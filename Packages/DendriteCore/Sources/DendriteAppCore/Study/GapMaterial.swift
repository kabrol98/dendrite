import DendriteCore
import Foundation

/// A question or card she missed, with Dendrite's checked text about it. Never a question written by ChatGPT, which no person has checked.
public struct MissedItem: Codable, Equatable, Identifiable {
    public let id: String
    public let isCard: Bool
    /// For an amino acid or functional group card, only what it is about.
    public let prompt: String
    /// Every choice, as text. Empty for a card.
    public var options: [String] = []
    /// Her answer. `nil` if it isn't known, or if she asked to see the right one.
    public var chosen: String?
    public var sawAnswer = false
    /// Empty if the prompt already says it.
    public var answer = ""
    public let explanation: String
    /// From the idea tags, if it has one: the idea it tests, and what people usually get wrong about it.
    public var ideaID, idea, mixUp: String?
}

extension [MissedItem] {
    /// What going over these holds back until tomorrow: they, and cards whose answer they show.
    @MainActor public func shownIDs(_ study: StudyModel) -> [String] {
        let ids = map(\.id)
        return ids + Set(ids.flatMap(study.cards.givenAway)).subtracting(ids).sorted()
    }
}

/// Everything about her work on one topic that the tutor is told, and that going over it alone shows. What she missed is fixed when a
/// session starts, so later misses aren't added. It never holds a score, a date, an exam's name or a note on one, or another topic:
/// those are in `TutorMemory`.
public struct GapMaterial: Codable, Equatable {
    public struct Lesson: Codable, Equatable {
        public let title, goal, mixUp: String
        /// What the steps teach. Their questions are left out.
        public let teaching, summary: [String]
    }
    public let topicID, topic: String
    /// The one to start with comes first, then other questions, then cards.
    public let missed: [MissedItem]
    /// Why she missed it on practice exams.
    public let examReasons: [String]
    public let lesson: Lesson?

    /// What is left of this to go over, from what the iPad holds now: `found` is her record on the topic today. Nothing is ever
    /// added. A tag or lesson that was still loading when she started stays out too, unless `isRebuilt`.
    public func keeping(_ found: GapMaterial?, isRebuilt: Bool = false) -> GapMaterial {
        let now = Dictionary((found?.missed ?? []).map { ($0.id, $0) }) { first, _ in first }
        let missed = missed.compactMap { old in
            now[old.id].map { item in
                var item = item
                if !isRebuilt, old.ideaID == nil { (item.ideaID, item.idea, item.mixUp) = (nil, nil, nil) }
                return item
            }
        }
        return GapMaterial(
            topicID: topicID, topic: found?.topic ?? topic, missed: missed, examReasons: examReasons.filter { found?.examReasons.contains($0) == true },
            lesson: isRebuilt || lesson != nil ? found?.lesson : nil)
    }

    /// "4 questions and 1 card"
    public var count: String { Self.count(questions: missed.count { !$0.isCard }, cards: missed.count(where: \.isCard)) }

    public static func count(questions: Int, cards: Int) -> String {
        [(questions, "question"), (cards, "card")].filter { $0.0 > 0 }.map { TopicCatalog.items($0.0, $0.1) }.joined(separator: " and ")
    }
}

extension GapMaterial.Lesson {
    public init(_ lesson: GuidedLesson) {
        (title, goal, mixUp, summary) = (lesson.title, lesson.goal, lesson.mixUp, lesson.summary)
        teaching = lesson.steps.map { ([$0.title + "."] + $0.teach + $0.workedExample).joined(separator: " ") } + lesson.conventions
    }
}

/// Finds what was missed in the saved answers.
@MainActor public struct MissedItems {
    public let study: StudyModel
    public let bank: QuestionBank
    public let lessons: [GuidedLesson]
    public let ideas: [StudyIdeas]

    /// Nothing for an item whose text is gone or hidden, nor for a passage question, which makes no sense without its passage.
    public func item(_ item: TopicStrengths.Item) -> MissedItem? {
        var found: MissedItem?
        switch item {
        case .question(let id):
            guard let question = bank.question(id), question.origin == .starter, question.passageID == nil else { return nil }
            let content = question.content
            let wrong = bank.record.uses.last { $0.questionID == id && $0.optionID != nil && $0.optionID != content.keyID }?.optionID
            let text = { (option: String?) in content.options.first { $0.id == option }?.text }
            found = MissedItem(id: id, isCard: false, prompt: content.prompt, options: content.options.map(\.text), chosen: text(wrong), answer: text(content.keyID) ?? "", explanation: content.explanation)
        case .lessonStep(let id): found = lessonQuestion(id)
        case .factCard(let id):
            guard let schedule = study.schedule, let card = schedule.card(id), !schedule.has(.flagged, id) else { return nil }
            guard let card = card.fact else { found = drill(card, schedule); break }
            found = MissedItem(id: id, isCard: true, prompt: card.prompt, answer: card.answer, explanation: card.explanation)
            // A right answer to the retry came after this one.
            switch miss(id, schedule)?.response {
            case .typed(let text, _): found?.chosen = text
            case .shown: found?.sawAnswer = true
            case .rated, .claimed, nil: break
            }
        case .structureCard(let id):
            guard let card = study.cards.card(id) else { return nil }
            found = MissedItem(id: id, isCard: true, prompt: card.summary, explanation: structure(card))
        }
        if let idea = ideas.lazy.compactMap({ $0.idea(for: item.id) }).first { found?.ideaID = idea.id; found?.idea = idea.name; found?.mixUp = idea.mixUp }
        return found
    }

    private func miss(_ cardID: String, _ schedule: CardSchedule) -> FactReview? {
        schedule.record.reviews.last { review in
            guard review.cardID == cardID else { return false }
            switch review.response { case .typed(_, let isRight): return !isRight; case .shown: return true; case .rated, .claimed: return false }
        }
    }

    /// An equation or pathway card, with the same numbers or steps as she had. It has the words of now, and
    /// her answer only if it was for exactly those and is wrong for them. Answers from before `MissedDrill` don't say what they were for.
    private func drill(_ card: RecallCard, _ schedule: CardSchedule) -> MissedItem? {
        let miss = card.isTyped ? miss(card.id, schedule) : schedule.record.reviews.last { $0.cardID == card.id && $0.response == .rated(.missed) }
        guard let miss else { return nil }
        // A damaged backup can hold any number, and the card had no more answers than these.
        let noted = study.missedDrills[card.id].flatMap { $0.reviewID == miss.id && (0..<schedule.timesAnswered(card.id)).contains($0.number) ? $0 : nil }
        guard let text = DrillText(card, number: noted?.number, in: study.cards) else { return nil }
        let isSameText = noted?.fingerprint == text.fingerprint
        var found = MissedItem(id: card.id, isCard: true, prompt: text.prompt, answer: text.answer, explanation: text.explanation)
        switch miss.response {
        case .typed where !isSameText: break
        case .typed(let typed, _):
            guard let chosen = text.chosen(typed) else { return nil }
            found.chosen = chosen
        case .shown: found.sawAnswer = true
        case .rated, .claimed: break
        }
        return found
    }

    /// Open work with the words of now for its equations and pathway cards. Nothing is added, removed or moved, so her place holds.
    public func updatingDrills(_ material: GapMaterial) -> GapMaterial {
        let missed = material.missed.map { old in
            guard old.isCard, study.cards.card(old.id)?.isDrill == true, var new = item(.factCard(old.id)) else { return old }
            (new.ideaID, new.idea, new.mixUp) = (old.ideaID, old.idea, old.mixUp)
            return new
        }
        return GapMaterial(topicID: material.topicID, topic: material.topic, missed: missed, examReasons: material.examReasons, lesson: material.lesson)
    }

    /// What she missed on a topic: the questions and cards behind its label, and the equations and controls she rated "Missed it".
    public func missed(_ standing: TopicStrengths.Standing) -> [TopicStrengths.Item] {
        (study.schedule?.ratedMissed(topicID: standing.id) ?? []).map { .factCard($0) } + standing.missed
    }

    private func structure(_ card: RecallCard) -> String {
        switch card.kind {
        case .aminoAcid(let question): study.deck.aminoAcids.first { $0.id == question.aminoAcidID }.map { "Side chain: \(ChemicalText.typeset($0.sideChain))" } ?? ""
        case .sideChain(let acid): "Side chain: \(ChemicalText.typeset(acid.sideChain))"
        case .group(let group), .groupDrawing(let group): ChemicalText.typeset(group.recognize)
        case .molecule(let molecule): "It has: " + molecule.parts.compactMap { part in study.groups?.groups.first { $0.id == part.groupID }?.name }.joined(separator: ", ")
        case .fact(let fact): fact.explanation
        // Their text is in `DrillText`.
        case .equation, .pathwayOrder, .pathwayStep: ""
        }
    }

    private func lessonQuestion(_ id: String) -> MissedItem? {
        var chosen: String?
        for entry in study.history.entries {
            guard case .attempt(let attempt) = entry.observation.body, attempt.itemID == id, case .answered(let option, isCorrect: false, _) = attempt.response else { continue }
            chosen = option
        }
        if let question = lessons.lazy.flatMap(\.questions).first(where: { $0.id == id }) {
            let text = { (option: String?) in question.options.first { $0.id == option }?.text }
            let why = question.replies[question.item.keyID] ?? ""
            let table = question.table.map { table in table.rows.map { zip(table.columns, $0).map { "\($0): \($1)" }.joined(separator: ", ") }.joined(separator: "\n") }
            return MissedItem(
                id: id, isCard: false, prompt: [question.scenario, table, question.prompt].compactMap { $0 }.joined(separator: "\n"), options: question.options.map(\.text),
                chosen: text(chosen), answer: text(question.item.keyID) ?? "", explanation: why.hasPrefix("Yes. ") ? String(why.dropFirst(5)) : why)
        }
        guard let step = Lesson.allCases.lazy.flatMap(\.steps).first(where: { $0.id == id }) else { return nil }
        let text = { (option: String?) in step.options.first { $0.id == option }?.text }
        return MissedItem(
            id: id, isCard: false, prompt: [step.scenario, step.prompt].filter { !$0.isEmpty }.joined(separator: "\n"), options: step.options.map(\.text),
            chosen: text(chosen), answer: text(step.item.keyID) ?? "", explanation: step.reply(to: step.item.keyID))
    }

    /// The one to start with first: from the idea missed most if there are tags, otherwise the latest. Questions come before cards.
    public func inOrder(_ items: [TopicStrengths.Item]) -> [MissedItem] {
        let found = items.reversed().compactMap(item), questions = found.filter { !$0.isCard }, cards = found.filter(\.isCard)
        let counts = Dictionary(found.compactMap(\.ideaID).map { ($0, 1) }, uniquingKeysWith: +)
        let start = questions.enumerated().max { a, b in
            (a.element.ideaID.flatMap { counts[$0] } ?? 0, -a.offset) < (b.element.ideaID.flatMap { counts[$0] } ?? 0, -b.offset)
        }?.element
        return [start].compactMap { $0 } + questions.filter { $0.id != start?.id } + cards
    }

    /// Questions on the topic that were never used, in a timed section either: first on the idea she starts with, then on the others she missed, then any.
    /// Ones that ship with the app come before ones made with ChatGPT.
    public func newQuestions(on topicID: String, after missed: [MissedItem], count: Int) -> [String] {
        let wanted = missed.compactMap(\.ideaID)
        func rank(_ question: BankQuestion) -> (Int, Int) {
            let idea = ideas.lazy.compactMap { $0.idea(for: question.id) }.first?.id
            let place = idea.flatMap { wanted.firstIndex(of: $0) }
            return (place == nil ? 2 : idea == wanted.first ? 0 : 1, question.origin == .starter ? 0 : 1)
        }
        return bank.unused.filter { $0.topicID == topicID }.enumerated()
            .sorted { a, b in (rank(a.element).0, rank(a.element).1, a.offset) < (rank(b.element).0, rank(b.element).1, b.offset) }
            .prefix(count).map(\.element.id)
    }
}
