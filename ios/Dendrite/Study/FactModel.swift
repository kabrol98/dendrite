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
    private var extra: ExtraCards?
    /// What counts and order are worked out for. `refresh` moves it on.
    private var moment: StudyMoment
    /// Built on the first answer that is not exact, to keep launch fast.
    @ObservationIgnored private lazy var answers = study.factCards.map { TypedAnswers(library: $0, deck: study.deck) }
    private static let extraKey = "facts.extra"
    static let coreNote = "Core cards are the facts most worth knowing for the MCAT."

    /// Everything the day's cards depend on.
    private struct Inputs: Equatable {
        let moment: StudyMoment
        let mcat: LocalDay?
        let exams: [LocalDay]
        let extra: ExtraCards?
        /// Logged lessons, by topic and title.
        let lessons: [String: String]
        /// Answers and marks, which only `write` changes.
        let changes: Int
    }
    /// What was worked out from the inputs, since every screen asks several times while drawing.
    private struct Plan {
        let inputs: Inputs
        let order: CardOrder
        let watchesLessons: Bool
        let offer: FactSchedule.Offer
        var reviewDays: [String: Int]?
        var forecast: FactForecast??
    }
    private var changes = 0
    @ObservationIgnored private var saved: Plan?

    init(study: StudyModel, exams: ExamPlanModel) {
        (self.study, self.exams) = (study, exams)
        (generation, moment) = (study.generation, study.now())
        read()
        exams.facts = self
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

    /// Depends on the exam calendar, the MCAT date and the logged lessons, so changing one changes it at once.
    var offer: FactSchedule.Offer? { plan?.offer }

    /// Reading the inputs each time also keeps the screens up to date.
    private var plan: Plan? {
        guard let schedule else { return nil }
        let lessons = Self.lessons(study)
        let inputs = Inputs(
            moment: moment, mcat: LocalDay(study.preferences.examDay), exams: exams.exams.map(\.day), extra: extra, lessons: lessons, changes: changes)
        if let saved, saved.inputs == inputs { return saved }
        let (order, watchesLessons) = if let saved, saved.inputs.lessons == lessons { (saved.order, saved.watchesLessons) } else { Self.order(schedule.library, lessons) }
        let offer = schedule.offer(at: moment, mcat: inputs.mcat, practiceExams: inputs.exams, extra: extra, order: order)
        saved = Plan(inputs: inputs, order: order, watchesLessons: watchesLessons, offer: offer)
        return saved
    }

    /// Logged lessons, by topic and title.
    private static func lessons(_ study: StudyModel) -> [String: String] {
        Dictionary(study.lessons.map { ($0.topicID, study.title(of: $0.topicID)) }) { first, _ in first }
    }

    /// Cards from logged lessons first. Also says whether there are any.
    private static func order(_ library: CardLibrary, _ lessons: [String: String]) -> (CardOrder, Bool) {
        guard !lessons.isEmpty else { return (library.order, false) }
        let topics = lessons.reduce(into: Set<String>()) { $0.formUnion(library.syllabus.topics(forLesson: $1.key, title: $1.value)) }
        return (CardOrder(library, watched: topics), library.cards.contains { $0.isCore && topics.contains($0.topicID) })
    }

    /// `reviewDays` for a plan of exams that is not saved yet, without a model.
    static func reviewDays(_ schedule: FactSchedule, _ study: StudyModel, exams: [LocalDay]) -> [String: Int] {
        let (now, order) = (study.now(), order(schedule.library, lessons(study)).0)
        let offer = schedule.offer(at: now, mcat: LocalDay(study.preferences.examDay), practiceExams: exams, extra: study.load(extraKey), order: order)
        return schedule.reviewDays(offer, at: now, order: order)
    }

    /// In how many days each review is expected. Coming up counts from this, so it agrees with Today.
    var reviewDays: [String: Int] {
        guard let schedule, let plan else { return [:] }
        if let days = plan.reviewDays { return days }
        let days = schedule.reviewDays(plan.offer, at: moment, order: plan.order)
        saved?.reviewDays = days
        return days
    }

    /// `nil` without an MCAT date ahead.
    var forecast: FactForecast? {
        guard let schedule, let plan else { return nil }
        if let forecast = plan.forecast { return forecast }
        let forecast = schedule.forecast(at: moment, mcat: plan.inputs.mcat, practiceExams: plan.inputs.exams, order: plan.order)
        saved?.forecast = .some(forecast)
        return forecast
    }

    /// The count on Today and in Recall.
    var status: String {
        guard let offer else { return "Nothing due" }
        let parts = [offer.due.isEmpty ? nil : "\(offer.due.count) due", offer.new.isEmpty ? nil : "\(offer.new.count) new"].compactMap { $0 }
        return parts.isEmpty ? "Nothing due" : parts.joined(separator: ", ")
    }

    /// The count with a rough time.
    var summary: String {
        guard let offer, offer.count > 0 else { return status }
        return "\(status) · about \(max(1, (offer.seconds + 30) / 60)) min"
    }

    /// Why today has this many, until the first answer of the day.
    var todayReason: String? {
        guard let schedule, let offer, !schedule.record.reviews.contains(where: { moment.days(since: $0.moment) == 0 }) else { return nil }
        let new = offer.new.count - offer.added
        var parts = offer.due.isEmpty ? [] : ["\(offer.due.count) \(offer.due.count == 1 ? "is" : "are") back for review."]
        if let waitingNote { parts.append(waitingNote) }
        if offer.added > 0 { parts.append("You added \(offer.added).") }
        if offer.isExtended {
            parts.append("You asked for more today.")
        } else if let pauseReason {
            parts.append(pauseReason)
        } else if new > 0 {
            parts.append(offer.later > 0 ? planNote : "\(new == 1 ? "This is the last new core card" : "These are the last new core cards").")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Reviews that don't fit today.
    var waitingNote: String? {
        guard let count = offer?.waiting.count, count > 0 else { return nil }
        let last = offer?.waiting.compactMap { reviewDays[$0] }.max() ?? 1
        return "\(count) more \(last == 1 ? "will wait until tomorrow" : "\(count == 1 ? "is" : "are") spread over the next \(last) days"), the most useful first."
    }

    /// How far the core cards will get, from what she has been doing. It is an estimate, and says so.
    var planNote: String {
        guard let core = schedule?.results.core, let offer else { return "" }
        guard core.correct < core.total else { return "You’ve met every core card." }
        guard let forecast else { return "Set your MCAT date to see how many core cards fit before it." }
        if offer.plan.pause == .finalWeeks {
            return "You’ve met \(core.correct) of \(core.total) core cards. The rest won’t come up before the MCAT unless you ask for more."
        }
        let pace = switch forecast.basis {
        case .assumed: "As a first guess, at about \(forecast.minutesPerDay) min a day"
        case .recent: "At your recent pace of about \(forecast.minutesPerDay) min a day"
        case .restarting: "If you pick this up again at about \(forecast.minutesPerDay) min a day"
        }
        guard !forecast.meetsAll else { return "\(pace), you’ll likely meet every core card before the last two weeks." }
        let first = plan?.watchesLessons == true ? "lessons you’ve logged, then some from every exam section" : "some from every exam section"
        return "\(pace), you’d meet about \(likelyMet(forecast)) of \(forecast.total) core cards before the last two weeks. The most useful come first: \(first)."
    }

    /// Rounded to tens, but never to fewer than she has met, and never to all.
    private func likelyMet(_ forecast: FactForecast) -> Int {
        let tens = (forecast.met + 5) / 10 * 10
        return forecast.met >= 50 && tens < forecast.total && tens >= schedule?.results.core.correct ?? 0 ? tens : forecast.met
    }

    /// What asking for more means.
    var moreNote: String { waitingNote.map { $0 + " There’s no need to do them now." } ?? planNote + " Each one you add now comes back for review tomorrow." }

    /// The line under "Coming up".
    var newSummary: String? {
        guard let offer, offer.new.count + offer.later > 0 else { return nil }
        let new = offer.new.isEmpty ? "No \(offer.introduced > 0 ? "more " : "")new fact cards today" : "\(offer.new.count) new fact \(offer.new.count == 1 ? "card" : "cards") today"
        guard offer.later > 0 else { return new + "." }
        if offer.plan.pause != .finalWeeks, let forecast, !forecast.meetsAll {
            // Counts what the estimate counts, not every card that is left.
            let more = likelyMet(forecast) - (schedule?.results.core.correct ?? 0) - (offer.new.count - offer.added)
            return more > 0 ? "\(new), and about \(more) more before the last two weeks." : new + "."
        }
        return offer.plan.pause == .finalWeeks ? "\(new). \(offer.later) won’t come up before the MCAT unless you ask for more." : "\(new), and \(offer.later) for later."
    }

    /// Why today has no new core cards.
    var pauseReason: String? {
        switch offer?.plan.pause {
        case .practiceExam: "No new cards today, because you have a practice exam."
        case .dayAfterPracticeExam: "No new cards today, so you can go over yesterday’s practice exam."
        case .finalWeeks: "No new cards in the last two weeks before the MCAT, so you can review."
        // Once she has met some today, there is nothing to explain.
        case nil: offer.map { !$0.waiting.isEmpty && $0.introduced == 0 && $0.later > 0 } == true ? "No new cards today, so you can catch up on reviews." : nil
        }
    }

    /// How many more cards the student can ask for now: reviews that wait, or else new cards.
    var moreCount: Int { offer.map { min(NewCardPlan.step, $0.waiting.isEmpty ? $0.later : $0.waiting.count) } ?? 0 }

    private var retries: [FactCard] {
        let due = Set(offer?.due ?? [])
        return schedule?.waitingForRetry.filter { due.contains($0.id) } ?? []
    }
    var waitingForRetry: Int { retries.count }
    var nextDueDay: LocalDay? { reviewDays.values.min().map(moment.localDay.adding) }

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
                moreCount > 0 ? FactAction(title: offer?.waiting.isEmpty == false ? "Review \(moreCount) more" : "Learn \(moreCount) more today") { self.askForMore() } : nil,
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
        } else if card.isCore || schedule.isKept(card) {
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
        early = retries.map(\.id)
        advance()
    }

    func askForMore() {
        guard let schedule, let offer, moreCount > 0, study.generation == generation else { return }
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
        changes += 1
        study.onAnswer()
        return true
    }
}
