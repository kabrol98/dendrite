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

/// Fact cards: which one is showing, how it was marked, and what is hidden or skipped. The counts on every screen and the
/// next card come from one `FactSchedule.Offer`, so they always agree.
@MainActor @Observable
final class FactModel {
    enum Result: Equatable {
        case typed(isRight: Bool, spelling: String?)
        /// A typed card's answer was shown, which counts as a miss.
        case shown
    }

    struct Notice: Equatable {
        let text: String
        let cardID: String
        let mark: FactMark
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
        guard let library = study.factCards else { return }
        do { schedule = FactSchedule(library: library, record: try study.store.facts()) } catch {
            study.saveFailed = true
            return
        }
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

    /// The line under "Coming up".
    var newSummary: String? {
        guard let offer, offer.new.count + offer.later > 0 else { return nil }
        let new = "\(offer.new.count) new fact \(offer.new.count == 1 ? "card" : "cards") today"
        guard offer.later > 0 else { return new + "." }
        return (offer.new.isEmpty ? "No more new fact cards today" : new) + ", and \(offer.later) for later."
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
        guard result != nil else { return }
        advance()
    }

    private func record(_ response: FactReview.Response) -> Bool {
        guard let card else { return false }
        let review = FactReview(id: UUID().uuidString, cardID: card.id, response: response, moment: study.now())
        guard write({ try study.store.append(review) }, then: { $0.reviews.append(review) }) else { return false }
        notice = nil
        return true
    }

    private func advance() {
        moment = study.now()
        if let next = scheduledNext { show(next, isEarly: false); return }
        while !early.isEmpty {
            if let next = schedule?.card(early.removeFirst()), schedule?.isScheduled(next) == true { show(next, isEarly: true); return }
        }
        show(nil, isEarly: false)
    }

    private var scheduledNext: FactCard? { offer.flatMap { schedule?.next(in: $0, at: moment) } }

    private func show(_ next: FactCard?, isEarly: Bool) {
        (card, self.isEarly, result, isRevealed, hint, text) = (next, isEarly, nil, false, nil, "")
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
        guard schedule != nil, result == nil, !isRevealed, text.isEmpty else { return }
        if let card, isEarly, schedule?.isScheduled(card) == true { explain(); return }
        if card != nil, scheduledNext == card { explain() } else { advance() }
    }

    func retryMissed() {
        guard card == nil else { return }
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
        guard set(mark, card.id, true) else { return }
        advance()
        notice = Notice(
            text: mark == .flagged ? "Hidden, and left out of your results. You can bring it back from Hidden and skipped."
                : "Skipped. It won’t come up again unless you bring it back from Hidden and skipped.",
            cardID: card.id, mark: mark, wasOpen: wasOpen)
        if wasEarly, wasOpen { early.insert(card.id, at: 0) }
    }

    /// Takes the mark back, and returns to the card if it had not been answered.
    func undo() {
        guard let notice, set(notice.mark, notice.cardID, false) else { return }
        self.notice = nil
        guard notice.wasOpen, result == nil, !isRevealed, text.isEmpty, let schedule, let undone = schedule.card(notice.cardID) else { refresh(); return }
        moment = study.now()
        let isWaiting = offer.map { !($0.due + $0.new).contains(undone.id) } ?? true
        show(undone, isEarly: isWaiting || early.first == undone.id)
        if early.first == undone.id { early.removeFirst() }
    }

    /// From the lists of cards. `isOn` false takes the mark back.
    @discardableResult
    func set(_ mark: FactMark, _ cardID: String, _ isOn: Bool) -> Bool {
        let moment = isOn ? study.now() : nil
        guard write({ try study.store.setMark(mark, cardID, moment) }, then: { $0.set(mark, cardID, moment) }) else { return false }
        if notice?.cardID == cardID { notice = nil }
        return true
    }

    /// After the lists close: the card on screen may be hidden now, or a new one offered.
    func listsClosed() {
        if let card, schedule?.isScheduled(card) == false { advance() } else { refresh() }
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
