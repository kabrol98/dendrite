import DendriteCore
import Foundation
import Observation

/// Practicing cards one at a time: today's review, or a session on one topic. Each answer is saved as it is given. The place
/// in the session and anything unsent are saved too, so leaving or closing the app only pauses it.
@MainActor @Observable
public final class RecallSession {
    public enum Scope: String { case review, topic }

    /// What is saved of an unfinished session.
    public struct Round: Codable, Equatable {
        public struct Answered: Codable, Equatable {
            public let id: String
            public var isRight: Bool
            /// The saved answer, for a fact, an equation or a pathway.
            public var reviewID: String?
            /// She had gone over the card that day, so a right answer isn't in the score. `nil` is no.
            public var isHeld: Bool?
            /// She rated it “Partly”. It counts as a miss, and only the summary tells them apart. `nil` is no.
            public var isPartial: Bool?
            public var isExtra: Bool { isRight && isHeld == true }
        }
        /// `yyyy-MM-dd`
        public var day: String
        public var topicID: String?
        /// `nil` is a mix.
        public var exercise: RecallExercise?
        /// A topic session's cards, in order. The review always asks the schedule.
        public var cards: [String] = []
        /// The first answer to each card. Later tries don't change it.
        public var answered: [Answered] = []
        /// Cards whose latest answer was not right.
        public var missed: [String] = []
        /// Missed cards still to try again, when she chose to.
        public var retries: [String] = []
        public var isRetrying = false
        public var current: String?
        public var text = ""
        public var entries: [String] = []
        /// The end screen is showing.
        public var isOver = false
        /// How `current` was answered. Saved, so a relaunch shows it again instead of taking a second answer. These can be
        /// missing from sessions saved earlier.
        public var result: Result?
        /// How a mix-up differs from the answer.
        public var note: String?
        /// The saved answer, for a fact, an equation or a pathway.
        public var reviewID: String?
        /// The card was added to the reviews because of this miss.
        public var wasAdded: Bool?
        /// How many answers an equation or pathway card had when it came up. Its question follows from this, so it stays the
        /// same after a relaunch, or when the other session asks the same card meanwhile.
        public var number: Int?
        /// The question and answer that `current` had when it was shown. An update can change them.
        public var wording: String?
    }

    public enum Result: Codable, Equatable {
        case right(spelling: String?)
        /// `named` is what the answer stands for, when that says more than the text.
        case wrong(typed: String, named: String?)
        /// The answer was shown, which counts as a miss.
        case shown
        /// Marked wrong, and the student said it was right.
        case claimed
        case molecule(MoleculeAnswer)

        public var isRight: Bool {
            switch self {
            case .right, .claimed: true
            case .wrong, .shown: false
            case .molecule(let answer): answer.isRight
            }
        }
    }

    public struct Notice: Equatable {
        public let text: String
        public let cardID: String
        /// The answer that Undo makes a miss again.
        public var reviewID: String?
        /// `nil` when Undo takes back "I was right".
        public let mark: FactMark?
        /// Where the session was, if the card had not been answered. Undo returns there.
        public let before: Round?
    }

    public let scope: Scope
    private let study: StudyModel
    public let plan: RecallPlan
    private let generation: Int
    public private(set) var round: Round { didSet { if round != oldValue { save() } } }
    public private(set) var result: Result? { get { round.result } set { round.result = newValue } }
    /// The answer of a card the student rates is showing.
    public private(set) var isRevealed = false { didSet { revealed = isRevealed ? study.now() : nil } }
    @ObservationIgnored private var revealed: StudyMoment?
    /// Asks for another try. Nothing was recorded.
    public private(set) var hint: String?
    /// Names in the list that need another try, by position.
    public private(set) var unclear: Set<Int> = []
    /// Why this card is showing. Set before the answer, which changes the schedule.
    public private(set) var reason: String?
    public var note: String? { round.note }
    public private(set) var notice: Notice?
    /// Changes with every new drawing, so the pad starts blank even when the same card comes back at once.
    public private(set) var attempt = 0
    /// What the pad last reported. Saved ink can be missing during the first stroke, or if saving it failed.
    public var padHasInk = false
    /// What ChatGPT made of this drawing, if she asked. Never saved: only her own rating is.
    public private(set) var drawingCheck: DrawingChecker.State?
    /// Asks before the first drawing is sent.
    public var asksToSend = false
    @ObservationIgnored private let checker: DrawingChecker?
    @ObservationIgnored public private(set) var checking: Task<Void, Never>?
    /// Its screen is showing, so midnight doesn't end it.
    @ObservationIgnored public var isOpen = false
    /// Built on the first answer that is not exact, to keep launch fast.
    @ObservationIgnored private lazy var answers = study.factCards.map { TypedAnswers(library: $0, deck: study.deck) }

    /// What the card on screen asks, made from its deck. Kept, since a screen asks for it every time it draws.
    private enum Drill { case problem(EquationDeck.Problem), ordering(PathwayDeck.Ordering) }
    @ObservationIgnored private var made: (key: String, drill: Drill)?

    private var key: String { "recall.\(scope.rawValue)" }

    public init(_ scope: Scope, study: StudyModel, plan: RecallPlan, checker: DrawingChecker? = nil) {
        self.checker = checker
        (self.scope, self.study, self.plan) = (scope, study, plan)
        generation = study.generation
        let today = study.now().localDay.description
        let saved: Round? = study.load("recall.\(scope.rawValue)")
        round = saved ?? Round(day: today)
        if round.day != today || (round.current != nil && card == nil) { drop() } else {
            dropOldWording()
            if card != nil, result == nil { explain() }
        }
    }

    /// An update changed the card on screen, so what she typed and its verdict no longer fit. The saved answer, the score and the
    /// reviews stay. Sessions saved earlier don't say which wording it was, so there only a verdict goes.
    private func dropOldWording() {
        guard let card, round.wording != wording(card), round.wording != nil || result != nil else { return }
        if result != nil { advance() } else { show(card) }
    }

    /// For a problem or an ordering, `round.number` says which one.
    private func wording(_ card: RecallCard) -> String {
        let parts: [String] = switch card.kind {
        case .fact(let fact): [fact.prompt, fact.answer] + (fact.typedItem?.acceptedAnswers ?? [])
        case .aminoAcid(let question): question.item.acceptedAnswers
        case .group(let group): group.item.acceptedAnswers
        case .molecule(let molecule): [molecule.name] + molecule.item.acceptedAnswers
        case .equation(let equation, .recall): [equation.name, equation.use, equation.equation]
        case .equation(_, .solve):
            problem.map { [$0.setup] + $0.givens.map(\.text) + $0.constants.map(\.text) + [$0.question, $0.answer.text] + $0.steps.map(\.text) } ?? []
        case .pathwayOrder(let pathway): [pathway.name] + (ordering.map { $0.shuffled + $0.solution } ?? []).flatMap { [$0.id, $0.event] }
        case .pathwayStep(let question):
            [question.step.event, question.step.reaction ?? ""] + (question.step.enzyme?.accepted ?? []) + question.step.activators + ["/"] + question.step.inhibitors
        case .sideChain, .groupDrawing: []
        }
        return parts.joined(separator: "\n")
    }

    private func save() {
        guard study.generation == generation else { return }
        study.save(key, round == Round(day: round.day) ? nil : round)
    }

    private func drop() {
        clearInk()
        round = Round(day: study.now().localDay.description)
        clearCard()
    }

    // MARK: What the screens show

    public var card: RecallCard? { round.current.flatMap(study.cards.card) }
    public var isOver: Bool { round.isOver }
    /// Stopped partway, so there is a place to return to.
    public var isPaused: Bool { round.current != nil && !round.isOver }
    public var hasAnswers: Bool { !round.answered.isEmpty }
    public var title: String { round.topicID.map(plan.name) ?? "Today’s review" }

    private func counts(_ id: String) -> Bool { plan.schedule.map { !$0.has(.flagged, id) } ?? true }
    /// "I know this already". Its answers stay in the score, but it doesn't come back.
    private func isSkipped(_ id: String) -> Bool { plan.schedule?.has(.known, id) == true }
    private var answered: [Round.Answered] { round.answered.filter { counts($0.id) } }
    /// Cards answered, out of those the session has.
    public var done: Int { answered.count }
    public var total: Int {
        guard scope == .topic else { return done + (plan.offer?.count ?? 0) }
        let given = Set(round.answered.map(\.id))
        return round.cards.count { counts($0) && (given.contains($0) || !isSkipped($0)) }
    }
    /// Right answers to cards she had just gone over. They are practice, and count for nothing.
    public var extra: Int { answered.count(where: \.isExtra) }
    /// The answers the score is out of.
    public var scored: Int { done - extra }
    public var right: Int { answered.count { $0.isRight && !$0.isExtra } }
    public var missed: [RecallCard] { round.missed.filter { counts($0) && !isSkipped($0) }.compactMap(study.cards.card) }
    /// Cards missed the first time that will come back in the daily review.
    public var firstMisses: [RecallCard] { answered.filter { !$0.isRight }.compactMap { study.cards.card($0.id) }.filter { plan.schedule?.isScheduled($0) != false } }
    /// How many of those she rated “Partly”.
    public var partialMisses: Int {
        let partly = Set(answered.filter { $0.isPartial == true }.map(\.id))
        return firstMisses.count { partly.contains($0.id) }
    }
    /// "The 2 you missed and the 1 you marked “Partly” will come back in your daily review." `nil` if none will.
    public var missesText: String? {
        let partly = partialMisses, missed = firstMisses.count - partly
        func the(_ count: Int, _ what: String) -> String? { count == 0 ? nil : "the \(count == 1 ? "one" : "\(count)") you \(what)" }
        let parts = [the(missed, "missed"), the(partly, "marked “Partly”")].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " and ").capitalizedFirst + " will come back in your daily review."
    }
    /// "Retry 3 missed", or "Retry 3 cards" when she marked any “Partly”.
    public var retryTitle: String { partialMisses == 0 ? "Retry \(retryCount) missed" : "Retry \(TopicCatalog.items(retryCount, "card"))" }
    public var progressText: String { "\(done) of \(total) done" }
    /// For the header of a question.
    public var position: String {
        if round.isRetrying { return "Trying again" }
        if scope == .review { return "\(plan.offer?.count ?? 0) left" }
        return "\(min(total, done + (result == nil ? 1 : 0))) of \(total)"
    }
    public var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }

    public var text: String {
        get { round.text }
        set { if newValue != round.text { round.text = newValue; if unclear.isEmpty { hint = nil } } }
    }
    public var entries: [String] { round.entries }

    /// The problem to solve. It has the same numbers until it is answered and left.
    public var problem: EquationDeck.Problem? { if case .problem(let problem) = drill { problem } else { nil } }
    /// The steps to put in order.
    public var ordering: PathwayDeck.Ordering? { if case .ordering(let ordering) = drill { ordering } else { nil } }

    private var drill: Drill? {
        guard let card, let number = round.number else { return nil }
        let key = "\(card.id).\(number)"
        if let made, made.key == key { return made.drill }
        let drill: Drill? = switch card.kind {
        case .equation(let equation, .solve): study.cards.equations.map { .problem($0.problem(for: equation, number: number)) }
        case .pathwayOrder(let pathway): study.cards.pathways.map { .ordering($0.ordering(for: pathway, number: number)) }
        default: nil
        }
        made = drill.map { (key, $0) }
        return drill
    }

    /// The steps in her order, or as first shown.
    public var steps: [PathwayDeck.Step] {
        guard let shown = ordering?.shuffled else { return [] }
        let moved = entries.compactMap { id in shown.first { $0.id == id } }
        // An update can have changed the steps.
        return moved.count == shown.count && Set(entries).count == shown.count ? moved : shown
    }

    /// Where she had each step that was out of place, counting from 1.
    public var misplaced: [String: Int] {
        guard case .wrong = result, let ordering else { return [:] }
        let ids = steps.map(\.id)
        return Dictionary(uniqueKeysWithValues: ordering.grade(ids).misplaced.map { id in (id, ids.firstIndex(of: id)! + 1) })
    }

    /// Ink is kept for each card. The review keeps the keys that drawings had before there were topics.
    public var inkKey: String? {
        guard let card else { return nil }
        let subject: String? = switch card.kind {
        case .sideChain(let acid): acid.id
        case .groupDrawing(let group): group.id
        default: nil
        }
        return subject.map { (scope == .review ? "ink.draw." : "ink.topic.") + $0 }
    }

    /// How many missed cards the end lists.
    public static let listed = 6

    /// Cards whose answer is on screen since an earlier day: this one and what it gives away, or at the end the missed codes and groups,
    /// which are named there. Not before that, or a retry would wait as well.
    public var shownSinceEarlierDay: [String] {
        let now = study.now()
        if isOver {
            guard round.day != now.localDay.description else { return [] }
            return firstMisses.prefix(Self.listed).filter { if case .group = $0.kind { true } else { $0.exercise == .code } }.map(\.id)
        }
        guard let card, let since = isRevealed ? revealed : result != nil ? study.schedule?.lastReviewed(card.id) : nil, now.days(since: since) != 0 else { return [] }
        return [card.id] + study.cards.givenAway(by: card.id)
    }

    // MARK: Starting and leaving

    /// Opens today's review where it was left, or at the first card.
    public func startReview() {
        guard scope == .review, study.generation == generation else { return }
        refresh()
        guard !isPaused else { return }
        round.isOver = false
        advance()
        // Only misses waiting for other cards are left, and there are none.
        if card == nil, !plan.retries.isEmpty { retryMissed() }
    }

    /// Replaces any other topic session. Its answers stay.
    public func start(topicID: String, _ exercise: RecallExercise?, length: Int) {
        guard let schedule = study.schedule else { return }
        plan.refresh()
        start(topicID: topicID, exercise, cards: schedule.session(topicID: topicID, exercise, length: length, at: study.now(), order: plan.order))
    }

    /// With exactly these cards, such as those of a lesson.
    public func start(topicID: String, _ exercise: RecallExercise? = nil, cards: [RecallCard]) {
        guard scope == .topic, study.generation == generation, !cards.isEmpty else { return }
        clearInk()
        round = Round(day: study.now().localDay.description, topicID: topicID, exercise: exercise, cards: cards.map(\.id))
        notice = nil
        advance()
    }

    /// Ends it. With no answers there is nothing to show, so the screen closes.
    public func stop() {
        clearInk()
        guard hasAnswers else { drop(); return }
        finish()
    }

    /// Leaves the end screen. The review's count goes on until the day changes.
    public func close() {
        if scope == .topic { drop() } else { notice = nil }
    }

    private func finish() {
        clearCard()
        (round.current, round.text, round.entries, round.retries, round.isRetrying, round.isOver) = (nil, "", [], [], false, true)
    }

    /// The missed cards once more, or those of the review that are waiting for other cards.
    public func retryMissed() {
        plan.refresh()
        let cards = CardSchedule.apart(toRetry)
        guard !cards.isEmpty else { return }
        (round.retries, round.isRetrying, round.isOver) = (cards.map(\.id), true, false)
        advance()
    }

    public var retryCount: Int { toRetry.count }

    /// In the review, those missed in it. Without any, those missed elsewhere that are still waiting.
    private var toRetry: [RecallCard] {
        guard scope == .review else { return missed }
        let (waiting, own) = (plan.retries, Set(missed))
        return own.isDisjoint(with: waiting) ? waiting : waiting.filter(own.contains)
    }

    /// Follows the schedule after time has passed, or after an exam or a mark changed. Never replaces a card in progress, unless it
    /// was hidden or skipped.
    public func refresh() {
        plan.refresh()
        guard study.generation == generation else { return }
        let today = study.now().localDay.description
        // What she did stays on screen until she leaves it.
        if round.isOver, isOpen { return }
        if round.day != today {
            if scope == .topic, !isOpen { drop(); return }
            let current = isInProgress ? round.current : nil
            if scope == .review {
                // An open answer is kept, and the rest is built again from what is due.
                round = Round(day: today, current: current, text: round.text, entries: round.entries, result: round.result, note: round.note, reviewID: round.reviewID, wasAdded: round.wasAdded, number: current == nil ? nil : round.number, wording: current == nil ? nil : round.wording)
                if current == nil, isOpen { advance() }
            } else {
                round.day = today
            }
        }
        guard let card else { return }
        // Hidden or skipped somewhere else. An answer to it would not count, so nothing of it is kept.
        if !card.isStructure, !counts(card.id) || isSkipped(card.id) { advance(); return }
        guard !isInProgress else {
            // She can have gone over it elsewhere since, and then it doesn't count any more.
            if result == nil { explain() }
            return
        }
        // She has just gone over it with its answer in view.
        if scope == .review, plan.schedule?.isHeld(card.id, at: study.now()) == true { advance(); return }
        // Something due may now go before a new card that hasn't been touched.
        if scope == .review, !round.isRetrying, plan.next != card { advance() } else { explain() }
    }

    private var isInProgress: Bool {
        result != nil || isRevealed || !round.text.isEmpty || !round.entries.isEmpty || padHasInk || inkKey.flatMap { study.load($0) as Data? } != nil
    }

    private func advance() {
        plan.refresh()
        if !round.isRetrying, let next = nextCard { show(next); return }
        while !round.retries.isEmpty {
            let id = round.retries.removeFirst()
            // At midnight the review's retries become due like any others, and must not come twice.
            if let next = study.cards.card(id), scope == .topic ? counts(id) && !isSkipped(id) : plan.schedule?.waitingForRetry(at: study.now()).contains(next) == true { show(next); return }
        }
        if round.isRetrying, scope == .review, let next = plan.next { round.isRetrying = false; show(next); return }
        finish()
    }

    private var nextCard: RecallCard? {
        guard scope == .topic else { return plan.next }
        let given = Set(round.answered.map(\.id))
        return round.cards.first { id in !given.contains(id) && counts(id) && !isSkipped(id) }.flatMap(study.cards.card)
    }

    private func show(_ next: RecallCard) {
        clearCard()
        (round.current, round.text, round.entries) = (next.id, "", [])
        round.number = next.isDrill ? study.schedule?.timesAnswered(next.id) ?? 0 : nil
        round.wording = wording(next)
        explain()
    }

    private func clearCard() {
        attempt += 1
        (round.result, round.note, round.reviewID, round.wasAdded, round.number, round.wording) = (nil, nil, nil, nil, nil, nil)
        (isRevealed, hint, unclear, padHasInk) = (false, nil, [], false)
        checking?.cancel()
        (checking, drawingCheck, asksToSend) = (nil, nil, false)
    }

    private func clearInk() {
        if let inkKey, (study.load(inkKey) as Data?) != nil, study.generation == generation { study.save(inkKey, nil as Data?) }
    }

    private func explain() { reason = card.map { study.reviewReason(for: $0) } }

    // MARK: Answering

    public func check() {
        guard let card, result == nil else { return }
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch card.kind {
        case .fact(let fact): if !typed.isEmpty, let item = fact.typedItem { check(typed, fact, item) }
        case .aminoAcid(let question): if !typed.isEmpty { check(typed, question) }
        case .group(let group): if !typed.isEmpty { check(typed, group) }
        case .molecule(let molecule): check(molecule)
        case .equation: if !typed.isEmpty, let problem { check(typed, problem) }
        case .pathwayOrder: if let ordering { check(ordering) }
        case .pathwayStep(let question): if !typed.isEmpty { check(typed, question) }
        case .sideChain, .groupDrawing: break
        }
    }

    private func check(_ typed: String, _ problem: EquationDeck.Problem) {
        switch problem.answer.read(typed) {
        case .unclear:
            let unit = problem.answer.unit
            ask("Type one number\(unit.isEmpty ? "" : " in \(unit)"), such as 2.5 or 3e8. This didn’t count.")
        case .right: if record(.typed(typed, isRight: true)) { result = .right(spelling: nil) }
        case .wrong(let slip):
            guard record(.typed(typed, isRight: false)) else { return }
            round.note = switch slip {
            case .sign: "The size is right, but the sign is not."
            case .powerOfTen: "The digits are right, but the power of ten is not. Check the units and the zeros."
            case nil: nil
            }
            result = .wrong(typed: typed, named: nil)
        }
    }

    private func check(_ ordering: PathwayDeck.Ordering) {
        // As first shown they are never in order, so an order she hasn't touched is not an answer.
        let ids = steps.map(\.id), grade = ordering.grade(ids)
        guard !entries.isEmpty, grade.isComplete else { return }
        let text = steps.map(\.shortID).joined(separator: ", ")
        guard record(.typed(text, isRight: grade.isRight)) else { return }
        result = grade.isRight ? .right(spelling: nil) : .wrong(typed: text, named: nil)
    }

    private func check(_ typed: String, _ question: PathwayDeck.Question) {
        switch study.cards.pathways?.read(typed, for: question) {
        case nil: break
        case .incomplete: ask(Self.partial(typed) + (question.step.enzyme?.isPair == true ? " Name the other enzyme too." : " Be more exact.") + " This didn’t count.")
        case .unclear: ask("That doesn’t say clearly which enzyme you mean. Check the spelling, or type the full name. This didn’t count.")
        case .wrong(let named): if record(.typed(typed, isRight: false)) { result = .wrong(typed: typed, named: named) }
        case .right(let spelling): if record(.typed(typed, isRight: true)) { result = .right(spelling: spelling) }
        }
    }

    private func check(_ typed: String, _ fact: FactCard, _ item: TypedItem) {
        switch answers?.read(typed, for: item) ?? .wrong {
        case .unclear: ask("That could be two different terms. Check the spelling. This didn’t count.")
        case .wrong: if record(.typed(typed, isRight: false)) { result = .wrong(typed: typed, named: nil) }
        case .right(let spelling): if record(.typed(typed, isRight: true)) { result = .right(spelling: spelling) }
        }
    }

    private func check(_ typed: String, _ question: AminoAcidDeck.Question) {
        guard let named = study.deck.recognized(typed, for: question) else {
            ask(question.asksForCode ? "Type one letter that stands for an amino acid. This didn’t count." : "That isn’t one of the 20 full names. Check the spelling. This didn’t count.")
            return
        }
        let attempt = question.item.grade(.answer(typed), reading: named.answer), isRight = attempt.response.isIndependentSuccess
        guard record(attempt) else { return }
        round.note = study.deck.contrast(for: question.aminoAcidID, confusedWith: isRight ? nil : named.aminoAcid.id)
        result = isRight ? .right(spelling: named.isExact ? nil : named.answer.lowercased())
            : .wrong(typed: typed, named: "\(named.aminoAcid.name.lowercased()) (\(named.aminoAcid.code1))")
    }

    private func check(_ typed: String, _ group: FunctionalGroupDeck.Group) {
        guard let deck = study.groups else { return }
        switch deck.read(typed, for: group) {
        case .partial: ask(Self.partial(typed) + " Be more exact. This didn’t count.")
        case .unclear: ask(Self.unclear(typed) + " Check the spelling. This didn’t count.")
        case .wrong(let other):
            guard record(group.item.grade(.answer(typed), reading: "")) else { return }
            round.note = other.flatMap { deck.note(on: group.id, and: $0) }
            result = .wrong(typed: typed, named: nil)
        case .right(let answer, let isExact):
            guard record(group.item.grade(.answer(typed), reading: answer)) else { return }
            result = .right(spelling: isExact ? nil : answer)
        }
    }

    private func check(_ molecule: FunctionalGroupDeck.Molecule) {
        addEntry()
        guard !entries.isEmpty, let deck = study.groups else { return }
        let read = deck.read(entries, for: molecule)
        guard !read.needsAnotherTry else {
            // Beside a full answer, a partial name is accepted.
            let again = read.entries.indices.filter { read.entries[$0] == .unclear || (read.entries[$0] == .partial && !read.missing.isEmpty) }, first = again[0]
            unclear = Set(again)
            ask(read.entries[first] == .partial ? Self.partial(entries[first]) + " Tap it to make it more exact. This didn’t count."
                : Self.unclear(entries[first]) + " Tap it to check the spelling. This didn’t count.")
            return
        }
        guard record(read.grade(entries)) else { return }
        unclear = []
        result = .molecule(MoleculeAnswer(molecule, entries, read, deck))
    }

    private func ask(_ text: String) { hint = text }
    private static func partial(_ text: String) -> String { "“\(text)” is true, but it isn’t the full answer." }
    private static func unclear(_ text: String) -> String { "“\(text)” isn’t a group name Dendrite knows." }

    // MARK: A list of groups

    /// Return or + in the field. On an empty field, Return checks the answer.
    public func submitEntry() { if text.allSatisfy(\.isWhitespace) { check() } else { addEntry() } }

    private func addEntry() {
        let name = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty else { return }
        round.text = ""
        guard !entries.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
        round.entries.append(name)
    }

    /// Puts a name back in the field. What was there is added first.
    public func editEntry(_ index: Int) {
        guard result == nil, entries.indices.contains(index) else { return }
        let name = entries[index]
        removeEntry(index)
        addEntry()
        round.text = name
    }

    public func removeEntry(_ index: Int) {
        guard result == nil, entries.indices.contains(index) else { return }
        round.entries.remove(at: index)
        unclear = Set(unclear.compactMap { $0 == index ? nil : $0 > index ? $0 - 1 : $0 })
        if unclear.isEmpty { hint = nil }
    }

    // MARK: Steps in order

    /// Puts a step at this place, and moves the ones between.
    public func moveStep(_ id: String, to index: Int) {
        var ids = steps.map(\.id)
        guard result == nil, let from = ids.firstIndex(of: id), ids.indices.contains(index), from != index else { return }
        ids.insert(ids.remove(at: from), at: index)
        round.entries = ids
    }

    // MARK: Showing and rating

    /// On a graded card that counts as a miss. On the others nothing is saved until the rating.
    public func reveal() {
        guard let card, result == nil, !isRevealed else { return }
        switch card.kind {
        case .fact(let fact) where fact.typedItem != nil: if record(.shown) { result = .shown }
        case .aminoAcid(let question):
            guard record(question.item.grade(.reveal)) else { return }
            (round.note, result) = (study.deck.contrast(for: question.aminoAcidID), .shown)
        case .group(let group): if record(group.item.grade(.reveal)) { result = .shown }
        case .molecule(let molecule):
            guard let deck = study.groups, record(molecule.item.grade(.reveal)) else { return }
            result = .molecule(MoleculeAnswer(molecule, [], deck.read([], for: molecule), deck, wasShown: true))
        case .equation, .pathwayOrder, .pathwayStep: if !card.isTyped { isRevealed = true } else if record(.shown) { result = .shown }
        case .fact, .sideChain, .groupDrawing: isRevealed = true
        }
        (hint, unclear) = (nil, [])
    }

    /// "Check my drawing". The first time, it only asks.
    public func checkDrawing() {
        guard let checker, checker.isOffered, card?.drawingCheck != nil, !isRevealed else { return }
        if checker.hasConsent { sendDrawing() } else { asksToSend = true }
    }

    public func agreeToSend() {
        checker?.consent()
        sendDrawing()
    }

    /// Shows the example at once, so she can compare and rate without waiting.
    private func sendDrawing() {
        guard let checker, let check = card?.drawingCheck, let inkKey, canWrite, !isRevealed else { return }
        reveal()
        drawingCheck = .checking
        let attempt = attempt
        checking = Task {
            let state = await checker.check(check, inkKey: inkKey)
            // She may have rated it already, or erased everything.
            if self.attempt == attempt, canWrite, drawingCheck == .checking { drawingCheck = state }
        }
    }

    /// Stops waiting. She rates it as if nothing had been asked.
    public func stopChecking() {
        guard drawingCheck == .checking else { return }
        checking?.cancel()
        drawingCheck = .failed(DrawingChecker.stopped)
    }

    /// The rating ChatGPT's answer points to. She confirms or changes it.
    public var suggestion: SelfGrade? { if case .done(let reply) = drawingCheck { reply.suggestion } else { nil } }

    /// Nothing is preselected while it checks, or when it can't tell.
    private var preselected: SelfGrade? {
        switch drawingCheck {
        case nil, .failed: .matched
        case .checking: nil
        case .done: suggestion
        }
    }

    public func rate(_ grade: SelfGrade) {
        guard isRevealed, let card else { return }
        if !card.isStructure {
            guard record(.rated(grade), isPartial: grade == .partial) else { return }
        } else {
            guard canWrite, study.recordDrawing(card.id, topicID: card.topicID, grade: grade) else { return }
            score(grade == .matched, isPartial: grade == .partial)
            clearInk()
        }
        advance()
    }

    public func next() {
        guard let result else { return }
        let claimed = result == .claimed ? card?.id : nil, reviewID = round.reviewID
        advance()
        if let claimed { notice = Notice(text: "Counted as right, as your own rating.", cardID: claimed, reviewID: reviewID, mark: nil, before: nil) }
    }

    private var canWrite: Bool { study.generation == generation }

    private func record(_ attempt: DendriteCore.Attempt) -> Bool {
        guard let card, canWrite, study.record(attempt, topicID: card.topicID) else { return false }
        score(attempt.response.isIndependentSuccess)
        return true
    }

    private func record(_ response: FactReview.Response, isPartial: Bool = false) -> Bool {
        guard let card, canWrite else { return false }
        let review = FactReview(id: UUID().uuidString, cardID: card.id, response: response, moment: study.now())
        // A miss always comes back, even on a card that was not in the reviews. An equation or pathway joins them with any answer.
        let isRight = response.outcome == .success, isAdded = card.fact != nil && !isRight && study.schedule?.isScheduled(card) == false
        let change: MarkChange? = isAdded ? (.added, card.id, review.moment) : nil
        let saved = study.writeFacts({ try study.store.append(review, with: change) }, then: {
            $0.reviews.append(review)
            $0.apply(change)
        })
        guard saved else { return false }
        (round.reviewID, round.wasAdded) = (review.id, isAdded)
        if response.outcome == .miss { study.noteMissedDrill(card, reviewID: review.id, number: round.number) }
        score(isRight, isPartial: isPartial)
        return true
    }

    private func score(_ isRight: Bool, isPartial: Bool = false) {
        guard let id = round.current else { return }
        (notice, hint) = (nil, nil)
        round.day = study.now().localDay.description
        if !round.answered.contains(where: { $0.id == id }) { round.answered.append(.init(id: id, isRight: isRight, reviewID: round.reviewID, isHeld: study.schedule?.isHeld(id, at: study.now()) == true ? true : nil, isPartial: isPartial ? true : nil)) }
        round.missed.removeAll { $0 == id }
        if !isRight { round.missed.append(id) }
    }

    // MARK: Cards the student disagrees with

    /// "I was right", after a typed miss. The answer stays as it was typed, and counts as the student's own rating.
    public func claim() {
        guard let card, let reviewID = round.reviewID, case .wrong = result, canWrite, plan.claim(reviewID, wasAdded: round.wasAdded == true) else { return }
        rescore(card.id, reviewID, true)
        result = .claimed
    }

    /// The answer counts as a miss again.
    private func takeBackClaim(_ reviewID: String?, on cardID: String) {
        guard canWrite, let reviewID, plan.takeBackClaim(reviewID) else { return }
        rescore(cardID, reviewID, false)
        if notice?.reviewID == reviewID { notice = nil }
        if result == .claimed, round.reviewID == reviewID { result = .wrong(typed: text.trimmingCharacters(in: .whitespacesAndNewlines), named: nil) } else { refresh() }
    }

    private func rescore(_ id: String, _ reviewID: String, _ isRight: Bool) {
        // Only a first answer is in the score. In the review, a later one can come without choosing to retry.
        if let index = round.answered.firstIndex(where: { $0.reviewID == reviewID }) { round.answered[index].isRight = isRight }
        round.missed.removeAll { $0 == id }
        if !isRight { round.missed.append(id) }
    }

    /// "I know this already" or "Looks wrong", for the card on screen.
    public func mark(_ mark: FactMark) {
        guard let card, !card.isStructure, canWrite else { return }
        let before = result == nil ? round : nil
        guard study.setMark(mark, card.id, true) else { return }
        advance()
        notice = Notice(
            text: mark == .flagged ? "Hidden, and left out of your results. You can bring it back from Hidden and skipped."
                : "Skipped. It won’t come up again unless you bring it back from Hidden and skipped.",
            cardID: card.id, mark: mark, before: before)
    }

    /// Takes the mark back, and returns to the card if it had not been answered.
    public func undo() {
        guard let notice else { return }
        guard let mark = notice.mark else { takeBackClaim(notice.reviewID, on: notice.cardID); return }
        guard canWrite, study.setMark(mark, notice.cardID, false) else { return }
        self.notice = nil
        plan.refresh()
        guard let before = notice.before, !isInProgress else { refresh(); return }
        clearCard()
        round = before
        explain()
    }

    // MARK: Buttons

    /// For the card on screen.
    public var actions: [RecallAction] {
        guard let card else { return [] }
        if isRevealed {
            return [SelfGrade.matched, .partial, .missed].map { grade in
                RecallAction(title: grade.title, label: grade == suggestion ? "\(grade.title), suggested" : nil, isPrimary: grade == preselected) { self.rate(grade) }
            }
        }
        let next = RecallAction(title: "Next", isPrimary: true, isDefault: true) { self.next() }
        switch result {
        case .wrong where !card.isStructure: return [next, RecallAction(title: "I was right", hint: "Counts this answer as right, as your own rating.") { self.claim() }]
        case .claimed: return [next, RecallAction(title: "Undo “I was right”", icon: "arrow.uturn.backward") { self.takeBackClaim(self.round.reviewID, on: card.id) }]
        case .some: return [next]
        case nil: break
        }
        let show = RecallAction(title: card.exercise == .draw ? "Show an example" : "Show answer", isPrimary: !card.isTyped && !offersCheck) { self.reveal() }
        if offersCheck { return [RecallAction(title: "Check my drawing", isPrimary: true, isEnabled: padHasInk) { self.checkDrawing() }, show] }
        guard card.isTyped else { return [show] }
        let canCheck = !text.allSatisfy(\.isWhitespace) || ([.find, .order].contains(card.exercise) && !entries.isEmpty)
        return [RecallAction(title: "Check answer", isPrimary: true, isEnabled: canCheck) { self.check() }, show]
    }

    /// Signed in and online, on a card that is drawn.
    public var offersCheck: Bool { card?.drawingCheck != nil && checker?.isOffered == true }

    public var markActions: [RecallAction] {
        guard card?.isStructure == false else { return [] }
        return [
            RecallAction(title: "I know this already", icon: "checkmark", hint: "Stops scheduling this card. You can bring it back.") { self.mark(.known) },
            RecallAction(title: "Looks wrong", icon: "flag", hint: "Hides this card and leaves it out of your results. You can bring it back.") { self.mark(.flagged) },
        ]
    }

    public var undoAction: RecallAction? {
        notice.map { notice in
            let label = switch notice.mark { case .flagged: "Undo hiding the card"; case nil: "Undo “I was right”"; default: "Undo skipping the card" }
            return RecallAction(title: "Undo", icon: "arrow.uturn.backward", label: label) { self.undo() }
        }
    }
}

/// How a list of groups compares with what is in the molecule.
public struct MoleculeAnswer: Codable, Equatable {
    public struct Part: Codable, Equatable, Identifiable {
        /// The group.
        public let id, name: String
        public let isFound: Bool
        /// How many times it occurs.
        public let count: Int
    }
    public struct Extra: Codable, Equatable, Identifiable { public let id, text: String; public var note: String? }

    public let isRight, wasShown: Bool
    public let parts: [Part]
    /// Names of groups that aren't there.
    public let wrong: [Extra]
    /// Right, but not asked for.
    public let also: [Extra]

    public init(_ molecule: FunctionalGroupDeck.Molecule, _ texts: [String], _ read: FunctionalGroupDeck.MoleculeResult, _ deck: FunctionalGroupDeck, wasShown: Bool = false) {
        (isRight, self.wasShown) = (read.isRight && !wasShown, wasShown)
        parts = molecule.parts.map { part in
            Part(id: part.groupID, name: deck.group(part.groupID)?.name ?? "", isFound: !read.missing.contains(part.groupID), count: part.occurrences.count)
        }
        let asked = Set(molecule.parts.map(\.groupID))
        var (wrong, also) = ([Extra](), [Extra]())
        for (text, entry) in zip(texts, read.entries) {
            switch entry {
            case .wrong(let groupID): wrong.append(Extra(id: text, text: "“\(text)” isn’t here.", note: groupID.flatMap { molecule.notes[$0] }))
            case .right(let groupIDs) where asked.isDisjoint(with: groupIDs):
                let name = groupIDs.first.flatMap(deck.group)?.name ?? text
                also.append(Extra(id: text, text: "\(name.prefix(1).uppercased() + name.dropFirst()) is there too. You didn’t need to name it."))
            case .right, .partial, .unclear: break
            }
        }
        (self.wrong, self.also) = (wrong, also)
    }

    public var verdict: String {
        let (found, all) = (parts.count(where: \.isFound), parts.count)
        if wasShown { return "Shown, so it will come back." }
        if isRight { return all == 1 ? "Correct. You found it." : "Correct. You found all \(all)." }
        if found == all { return "Not quite. You found \(all == 1 ? "it" : "all \(all)"), but added \(wrong.count == 1 ? "one that isn’t" : "\(wrong.count) that aren’t") here. It will come back." }
        return "Not quite. You found \(found) of \(all). It will come back."
    }

    /// The first one missed, or else the first.
    public var firstShown: String? { (parts.first { !$0.isFound } ?? parts.first)?.id }
}

extension FunctionalGroupDeck {
    /// The note on exactly these two groups.
    public func note(on id: String, and other: String) -> String? { contrasts.first { $0.groupIDs == [id, other] }?.note }
}

extension SelfGrade {
    public var title: String {
        switch self {
        case .matched: "Got it"
        case .partial: "Partly"
        case .missed: "Missed it"
        }
    }
}
