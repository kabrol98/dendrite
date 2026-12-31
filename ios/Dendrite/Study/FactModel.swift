import DendriteCore
import Foundation
import Observation

extension CardLibrary {
    /// The cards that ship with the app. A broken file is left out, and `nil` means none could be read, so a content
    /// mistake cannot lock the student out. The package's tests check the same files and fail instead.
    static func bundled(_ syllabus: Syllabus?) -> CardLibrary? {
        guard let syllabus = syllabus ?? bundledSyllabus() else { return nil }
        return load(syllabus, syllabus.categories.compactMap { category in
            Bundle.main.url(forResource: category.id, withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        })
    }

    static func bundledSyllabus() -> Syllabus? {
        Bundle.main.url(forResource: "syllabus", withExtension: "json").flatMap { try? Syllabus(Data(contentsOf: $0)) }
    }

    static func load(_ syllabus: Syllabus, _ files: [Data]) -> CardLibrary? {
        if let library = try? CardLibrary(syllabus: syllabus, cardFiles: files) { return library.cards.isEmpty ? nil : library }
        // Keep each file that loads beside those before it.
        var (good, library): ([Data], CardLibrary?) = ([], nil)
        for file in files {
            guard let next = try? CardLibrary(syllabus: syllabus, cardFiles: good + [file]) else { continue }
            (good, library) = (good + [file], next)
        }
        return library?.cards.isEmpty == false ? library : nil
    }
}

/// A button. The screens only draw these, so the tests press the same ones as the student.
@MainActor struct FactAction: Identifiable {
    let title: String
    var icon: String?
    var label: String?
    var hint: String?
    var isPrimary = false
    var isDefault = false
    var isEnabled = true
    let run: @MainActor () -> Void
    nonisolated var id: String { title }
}

/// Fact cards: which one is showing, how it was marked, and what is hidden or skipped. The counts on every screen and the
/// next card come from one `FactSchedule.Offer`, so they always agree.
@MainActor @Observable
final class FactModel {
    enum Result: Equatable {
        case typed(isRight: Bool, spelling: String?)
        /// A typed card's answer was shown, which counts as a miss.
        case shown
        /// Marked wrong, and the student said it was right.
        case claimed
    }

    struct ResultRow: Equatable, Identifiable {
        let title: String
        let count, total: Int
        var id: String { title }
    }

    struct Notice: Equatable {
        let text: String
        let cardID: String
        /// `nil` when Undo takes back "I was right".
        let mark: FactMark?
        var reviewID: String?
        /// The card had not been answered, so Undo returns to it.
        let wasOpen: Bool
    }

    private let study: StudyModel
    private let exams: ExamPlanModel
    private let generation: Int
    /// `nil` when no card file could be read.
    private(set) var schedule: FactSchedule?
    private(set) var card: FactCard?
    private(set) var result: Result?
    /// The answer of a card the student rates is showing.
    private(set) var isRevealed = false
    /// Asks for another try when the text could be two terms. Nothing is recorded.
    private(set) var hint: String?
    /// Why this card is showing. Set before the answer, which changes the schedule.
    private(set) var reason: String?
    private(set) var notice: Notice?
    var text = "" { didSet { if text != oldValue { hint = nil } } }
    /// Missed cards the student chose not to wait for, each shown once.
    private var early: [String] = []
    /// The typed miss on screen.
    private var missID: String?
    private var isEarly = false
    private var extra: ExtraNewCards?
    /// What counts and order are worked out for. `refresh` moves it on.
    private var moment: StudyMoment
    /// Built on the first answer that is not exact, to keep launch fast.
    @ObservationIgnored private lazy var answers = study.factCards.map { TypedAnswers(library: $0, deck: study.deck) }
    private static let extraKey = "facts.extra"

    init(study: StudyModel, exams: ExamPlanModel) {
        (self.study, self.exams) = (study, exams)
        (generation, moment) = (study.generation, study.now())
        read()
    }

    /// The saved answers could not be read. They stay as they are, and `refresh` tries again.
    private(set) var isUnreadable = false
    static let unreadableNote = "Your fact card answers can’t be read right now, so the cards are not shown. Nothing was changed. Close Dendrite and open it again."

    private func read() {
        guard let library = study.factCards else { return }
        guard let record = try? study.store.facts() else { isUnreadable = true; return }
        isUnreadable = false
        schedule = FactSchedule(library: library, record: record)
        extra = study.load(Self.extraKey)
        advance()
    }

    // MARK: What the screens show

    /// While this is false the app shows no way in.
    var hasCards: Bool { schedule != nil }

    /// Depends on the exam calendar and the MCAT date, so changing either changes it at once.
    var offer: FactSchedule.Offer? {
        schedule?.offer(at: moment, mcat: LocalDay(study.preferences.examDay), practiceExams: exams.exams.map(\.day), extra: extra)
    }

    /// The count on Today and in Recall.
    var status: String {
        guard let offer else { return "Nothing due" }
        let parts = [offer.due.isEmpty ? nil : "\(offer.due.count) due", offer.new.isEmpty ? nil : "\(offer.new.count) new"].compactMap { $0 }
        return parts.isEmpty ? "Nothing due" : parts.joined(separator: ", ")
    }

    /// The count with a rough time: seconds for each card, more for a new one and for one the student explains.
    var summary: String {
        guard let schedule, let offer, offer.count > 0 else { return status }
        func seconds(_ ids: [String], typed: Int, rated: Int) -> Int { ids.reduce(0) { $0 + (schedule.card($1)?.typedItem == nil ? rated : typed) } }
        let total = seconds(offer.due, typed: 20, rated: 40) + seconds(offer.new, typed: 40, rated: 60)
        return "\(status) · about \(max(1, (total + 30) / 60)) min"
    }

    /// Why today has this many, until the first answer of the day.
    var todayReason: String? {
        guard let schedule, let offer, !schedule.record.reviews.contains(where: { moment.days(since: $0.moment) == 0 }) else { return nil }
        let new = offer.new.count - offer.added
        var parts = offer.due.isEmpty ? [] : ["\(offer.due.count) \(offer.due.count == 1 ? "is" : "are") back for review."]
        if offer.added > 0 { parts.append("You added \(offer.added).") }
        if offer.isExtended {
            parts.append("You asked for more new cards today.")
        } else if let pauseReason {
            parts.append(pauseReason)
        } else if new > 0 {
            let why = switch (offer.leftOver, offer.later) {
            case (_, 0): "\(new == 1 ? "This is the last new core card" : "These are the last new core cards")."
            case (nil, _): "\(new) new a day until you set your MCAT date."
            case (0?, _): "\(new) new today keeps you on pace to meet every core card before the last two weeks."
            case (let left?, _): "\(new) new is the most for one day, and \(Self.cards(left)) won’t fit before the MCAT."
            }
            parts.append(why)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func cards(_ count: Int) -> String { "\(count) core \(count == 1 ? "card" : "cards")" }

    /// What asking for more means. Says that every card will come only when the plan reaches them all.
    var moreNote: String {
        let pace = switch (offer?.leftOver, offer?.plan.pause) {
        case (nil, _): "Set your MCAT date to spread new cards so you can meet them all in time."
        case (0?, _): "If you keep up each day, you’ll meet every core card before the last two weeks."
        case (let left?, .finalWeeks): "\(Self.cards(left)) won’t come up before the MCAT unless you ask for more."
        case (let left?, _): "Even at \(NewCardPlan.maximum) a day, \(Self.cards(left)) won’t fit before the MCAT unless you ask for more."
        }
        return pace + " Each one you add now comes back for review tomorrow."
    }

    /// The line under "Coming up".
    var newSummary: String? {
        guard let offer, offer.new.count + offer.later > 0 else { return nil }
        let new = "\(offer.new.count) new fact \(offer.new.count == 1 ? "card" : "cards") today"
        let left = offer.leftOver ?? 0, later = offer.later - left
        let parts = [offer.new.isEmpty ? "No more new fact cards today" : new, later > 0 ? "\(later) for later" : nil, left > 0 ? "\(left) that won’t fit before the MCAT" : nil]
            .compactMap { $0 }
        return (parts.count == 1 ? parts[0] : parts.dropLast().joined(separator: ", ") + ", and " + parts.last!) + "."
    }

    /// Why today has no new cards.
    var pauseReason: String? {
        switch offer?.plan.pause {
        case .practiceExam: "No new cards today, because you have a practice exam."
        case .dayAfterPracticeExam: "No new cards today, so you can go over yesterday’s practice exam."
        case .finalWeeks: "No new cards in the last two weeks before the MCAT, so you can review."
        case nil: nil
        }
    }

    /// How many more new cards the student can ask for now.
    var moreCount: Int { min(NewCardPlan.step, offer?.later ?? 0) }

    var waitingForRetry: Int { schedule?.waitingForRetry.count ?? 0 }
    var nextDueDay: LocalDay? { schedule?.pending.map { $0.daysUntilDue(at: moment) }.min().map(moment.localDay.adding) }

    var scoredRows: [ResultRow] {
        let results = schedule?.results ?? .init()
        return [
            ResultRow(title: "Core cards started", count: results.core.correct, total: results.core.total),
            ResultRow(title: "Typed right, without help", count: results.typed.correct, total: results.typed.total),
        ]
    }

    /// The student's own word, kept apart from the typed answers.
    var ratingRows: [ResultRow] {
        let rated = schedule?.results.rated ?? [:], total = rated.values.reduce(0, +)
        return [SelfGrade.matched, .partial, .missed].map { ResultRow(title: $0.title, count: rated[$0] ?? 0, total: total) }
    }

    // MARK: Buttons

    /// For the card on screen, or for the end of the round.
    var actions: [FactAction] {
        guard let card else {
            return [
                waitingForRetry > 0 ? FactAction(title: "Retry missed cards", isPrimary: true) { self.retryMissed() } : nil,
                moreCount > 0 ? FactAction(title: "Learn \(moreCount) more today") { self.askForMore() } : nil,
            ].compactMap { $0 }
        }
        if isRevealed { return [SelfGrade.matched, .partial, .missed].map { grade in FactAction(title: grade.title, isPrimary: grade == .matched) { self.rate(grade) } } }
        let next = FactAction(title: "Next", isPrimary: true, isDefault: true) { self.next() }
        switch result {
        case .typed(isRight: false, _): return [next, FactAction(title: "I was right", hint: "Counts this answer as right, as your own rating.") { self.claim() }]
        case .claimed: return [next, FactAction(title: "Undo “I was right”", icon: "arrow.uturn.backward") { self.takeBackClaim(on: card.id) }]
        case .typed, .shown: return [next]
        case nil: break
        }
        let show = FactAction(title: "Show answer", isPrimary: card.typedItem == nil) { self.reveal() }
        guard card.typedItem != nil else { return [show] }
        return [FactAction(title: "Check answer", isPrimary: true, isEnabled: !text.trimmingCharacters(in: .whitespaces).isEmpty) { self.check() }, show]
    }

    var markActions: [FactAction] {
        [
            FactAction(title: "I know this already", icon: "checkmark", hint: "Stops scheduling this card. You can bring it back.") { self.mark(.known) },
            FactAction(title: "Looks wrong", icon: "flag", hint: "Hides this card and leaves it out of your results. You can bring it back.") { self.mark(.flagged) },
        ]
    }

    var undoAction: FactAction? {
        notice.map { notice in
            let label = switch notice.mark { case .flagged: "Undo hiding the card"; case nil: "Undo “I was right”"; default: "Undo skipping the card" }
            return FactAction(title: "Undo", icon: "arrow.uturn.backward", label: label) { self.undo() }
        }
    }

    /// For a card in the list of all cards.
    func listActions(_ card: FactCard) -> [FactAction] {
        guard let schedule else { return [] }
        func change(_ title: String, _ icon: String?, _ mark: FactMark, _ isOn: Bool) -> FactAction {
            FactAction(title: title, icon: icon) { self.set(mark, card.id, isOn) }
        }
        if schedule.has(.flagged, card.id) { return [change("Bring back", nil, .flagged, false)] }
        var actions: [FactAction] = []
        if schedule.has(.known, card.id) {
            actions.append(change("Bring back", nil, .known, false))
        } else if card.isCore {
            actions.append(change("I know this already", "checkmark", .known, true))
        } else if schedule.has(.added, card.id) {
            actions.append(change("Remove from my reviews", "minus", .added, false))
        } else {
            actions.append(change("Add to my reviews", "plus", .added, true))
        }
        if schedule.claim(on: card.id) != nil {
            actions.append(FactAction(title: "Undo “I was right”", icon: "arrow.uturn.backward") { self.takeBackClaim(on: card.id) })
        }
        return actions + [change("Looks wrong", "flag", .flagged, true)]
    }

    func name(of topicID: String) -> String { schedule?.library.syllabus.topics.first { $0.id == topicID }?.name ?? "" }

    // MARK: Practicing

    func check() {
        guard let card, let item = card.typedItem, result == nil else { return }
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        switch answers?.read(typed, for: item) ?? .wrong {
        case .unclear: hint = "That could be two different terms. Check the spelling. This didn’t count."
        case .wrong: if record(.typed(typed, isRight: false)) { result = .typed(isRight: false, spelling: nil) }
        case .right(let spelling): if record(.typed(typed, isRight: true)) { result = .typed(isRight: true, spelling: spelling) }
        }
    }

    /// Shows the answer. On a typed card that counts as a miss. On the others nothing is saved until the rating.
    func reveal() {
        guard let card, result == nil, !isRevealed else { return }
        if card.typedItem == nil { isRevealed = true } else if record(.shown) { result = .shown }
    }

    func rate(_ grade: SelfGrade) {
        guard isRevealed, record(.rated(grade)) else { return }
        advance()
    }

    func next() {
        guard let result else { return }
        let claimed = result == .claimed ? card.flatMap { schedule?.claim(on: $0.id) } : nil
        advance()
        guard let claimed else { return }
        notice = Notice(text: "Counted as right, as your own rating.", cardID: claimed.cardID, mark: nil, reviewID: claimed.id, wasOpen: false)
    }

    /// "I was right", after a typed miss. The answer stays as it was typed, and counts as the student's own rating.
    func claim() {
        guard result == .typed(isRight: false, spelling: nil), let missID, setClaimed(true, missID) else { return }
        result = .claimed
    }

    /// The answer counts as a miss again. Works at any later time, from the list of cards.
    func takeBackClaim(on cardID: String) {
        guard let review = schedule?.claim(on: cardID), setClaimed(false, review.id) else { return }
        if notice?.reviewID == review.id { notice = nil }
        if result == .claimed, missID == review.id { result = .typed(isRight: false, spelling: nil) } else { refresh() }
    }

    private func setClaimed(_ isClaimed: Bool, _ reviewID: String) -> Bool {
        write({ try study.store.setClaimed(isClaimed, reviewID) }, then: { _ = $0.setClaimed(isClaimed, reviewID) })
    }

    private func record(_ response: FactReview.Response) -> Bool {
        guard let card else { return false }
        let review = FactReview(id: UUID().uuidString, cardID: card.id, response: response, moment: study.now())
        guard write({ try study.store.append(review) }, then: { $0.reviews.append(review) }) else { return false }
        (notice, missID) = (nil, review.id)
        return true
    }

    private func advance() {
        moment = study.now()
        if let next = scheduledNext { show(next, isEarly: false); return }
        while !early.isEmpty {
            let id = early.removeFirst()
            if let next = schedule?.waitingForRetry.first(where: { $0.id == id }) { show(next, isEarly: true); return }
        }
        show(nil, isEarly: false)
    }

    private var scheduledNext: FactCard? { offer.flatMap { schedule?.next(in: $0, at: moment) } }

    private func show(_ next: FactCard?, isEarly: Bool) {
        (card, self.isEarly, result, isRevealed, hint, text) = (next, isEarly, nil, false, nil, "")
        // After midnight the same cards are also due, and must not come twice.
        early.removeAll { $0 == next?.id }
        explain()
    }

    private func explain() {
        guard let schedule, let card else { reason = nil; return }
        guard let review = schedule.queue.pending.first(where: { $0.cardID == card.id }) else { reason = StudyModel.newCardReason; return }
        reason = study.reviewReason(review) { moment in
            ReviewReason(review, fact: schedule.record.reviews.last { $0.id == review.reasonObservationID }, now: moment)
        }
    }

    /// Follows the schedule after time has passed, or after an exam or a mark changed. Never replaces a card in progress.
    func refresh() {
        moment = study.now()
        if isUnreadable, study.generation == generation { read(); return }
        guard schedule != nil, result == nil, !isRevealed, text.isEmpty else { return }
        if let card, isEarly, schedule?.isScheduled(card) == true { explain(); return }
        if card != nil, scheduledNext == card { explain() } else { advance() }
    }

    func retryMissed() {
        guard card == nil else { return }
        moment = study.now()
        early = schedule?.waitingForRetry.map(\.id) ?? []
        advance()
    }

    func askForMore() {
        guard let schedule, let offer, offer.later > 0, study.generation == generation else { return }
        let more = schedule.more(than: offer, at: moment)
        do { try study.store.saveSetting(Self.extraKey, JSONEncoder().encode(more)) } catch { study.saveFailed = true; return }
        extra = more
        refresh()
    }

    // MARK: Marks

    /// "I know this already" or "Looks wrong", for the card on screen.
    func mark(_ mark: FactMark) {
        guard let card else { return }
        let (wasOpen, wasEarly) = (result == nil, isEarly)
        guard change(mark, card.id, true) else { return }
        advance()
        notice = Notice(
            text: mark == .flagged ? "Hidden, and left out of your results. You can bring it back from Hidden and skipped."
                : "Skipped. It won’t come up again unless you bring it back from Hidden and skipped.",
            cardID: card.id, mark: mark, wasOpen: wasOpen)
        if wasEarly, wasOpen { early.insert(card.id, at: 0) }
    }

    /// Takes the mark back, and returns to the card if it had not been answered.
    func undo() {
        guard let notice else { return }
        guard let mark = notice.mark else { takeBackClaim(on: notice.cardID); return }
        guard change(mark, notice.cardID, false) else { return }
        self.notice = nil
        guard notice.wasOpen, result == nil, !isRevealed, text.isEmpty, let schedule, let undone = schedule.card(notice.cardID) else { refresh(); return }
        moment = study.now()
        let isWaiting = offer.map { !($0.due + $0.new).contains(undone.id) } ?? true
        show(undone, isEarly: isWaiting || early.first == undone.id)
    }

    /// From the lists of cards. `isOn` false takes the mark back. The card on screen may be hidden now, or a new one offered.
    func set(_ mark: FactMark, _ cardID: String, _ isOn: Bool) {
        guard change(mark, cardID, isOn) else { return }
        if let card, schedule?.isScheduled(card) == false { advance() } else { refresh() }
    }

    private func change(_ mark: FactMark, _ cardID: String, _ isOn: Bool) -> Bool {
        let moment = isOn ? study.now() : nil
        guard write({ try study.store.setMark(mark, cardID, moment) }, then: { $0.set(mark, cardID, moment) }) else { return false }
        if notice?.cardID == cardID { notice = nil }
        return true
    }

    // MARK: Saving

    /// Changes what is shown only after the store has it. Data that was erased or replaced is never written to.
    private func write(_ change: () throws -> Void, then update: (inout FactRecord) -> Void) -> Bool {
        guard let schedule, study.generation == generation else { return false }
        do { try change() } catch {
            study.saveFailed = true
            return false
        }
        var record = schedule.record
        update(&record)
        self.schedule = FactSchedule(library: schedule.library, record: record)
        return true
    }
}
