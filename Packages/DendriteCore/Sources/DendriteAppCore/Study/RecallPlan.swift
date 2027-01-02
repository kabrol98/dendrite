import DendriteCore
import Foundation
import Observation

extension Syllabus {
    /// With the words that search knows. A mistake in those leaves search with the names of topics, and the rest as it was.
    public static func bundled() throws -> Syllabus {
        let syllabus = try CurriculumResources.data(named: "syllabus")
        if let words = try? CurriculumResources.data(named: "search_words"), let full = try? Syllabus(syllabus, searchWords: words) { return full }
        return try Syllabus(syllabus)
    }
}

extension CardLibrary {
    /// The cards that ship with the app. A broken file is left out, and `nil` means none could be read, so a content
    /// mistake cannot lock the student out. The package's tests check the same files and fail instead.
    public static func bundled(_ syllabus: Syllabus?) -> CardLibrary? {
        guard let syllabus = syllabus ?? bundledSyllabus() else { return nil }
        return load(syllabus, syllabus.categories.compactMap { category in
            try? CurriculumResources.data(named: category.id)
        })
    }

    public static func bundledSyllabus() -> Syllabus? { try? .bundled() }

    public static func load(_ syllabus: Syllabus, _ files: [Data]) -> CardLibrary? {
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
@MainActor public struct RecallAction: Identifiable {
    public let title: String
    public var icon: String?
    public var label: String?
    public var hint: String?
    public var isPrimary = false
    public var isDefault = false
    public var isEnabled = true
    public let run: @MainActor () -> Void
    public nonisolated var id: String { title }

    public init(
        title: String,
        icon: String? = nil,
        label: String? = nil,
        hint: String? = nil,
        isPrimary: Bool = false,
        isDefault: Bool = false,
        isEnabled: Bool = true,
        run: @escaping @MainActor () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.label = label
        self.hint = hint
        self.isPrimary = isPrimary
        self.isDefault = isDefault
        self.isEnabled = isEnabled
        self.run = run
    }
}

/// What today's review holds and when the rest comes back. Every screen's counts and the next card come from one
/// `CardSchedule.Offer`, so they always agree.
@MainActor @Observable
public final class RecallPlan {
    public struct ResultRow: Equatable, Identifiable {
        public let title: String
        public let count, total: Int
        public var id: String { title }
    }

    /// Today's review as Today and Recall show it.
    public struct Today: Equatable {
        public let title, line: String
        public var note: String?
        /// Starts or continues the review.
        public var start: String?
        /// Asks for more once it is done.
        public var more: String?
    }

    private let study: StudyModel
    private let exams: ExamPlanModel
    private let generation: Int
    private var extra: ExtraCards?
    /// What counts and order are worked out for. `refresh` moves it on.
    private var moment: StudyMoment
    private static let extraKey = "facts.extra"
    public static let coreNote = "Core cards are the facts and structures most worth knowing for the MCAT."
    public static let unreadableNote = "Your saved answers can’t be read right now, so the review is not shown. Nothing was changed. Close Dendrite and open it again."

    /// Everything the day's cards depend on.
    private struct Inputs: Equatable {
        let moment: StudyMoment
        let mcat: LocalDay?
        let exams: [LocalDay]
        let extra: ExtraCards?
        /// Logged lessons, by topic and title.
        let lessons: [String: String]
        /// Answers and marks.
        let changes: Int
        /// The mistake log and the question bank could be read.
        let isComplete: Bool
    }
    /// What was worked out from the inputs, since every screen asks several times while drawing.
    private struct Plan {
        let inputs: Inputs
        let order: CardOrder
        let watchesLessons: Bool
        let offer: CardSchedule.Offer
        var reviewDays: [String: Int]?
        var forecast: CardForecast??
    }
    @ObservationIgnored private var saved: Plan?
    /// Broad topics that need work. Worked out once a day and saved with the answers, so changing an older record doesn't move
    /// today's cards, not even after a relaunch. A backup brings its own.
    private struct WeakTopics: Codable { let day: String; let topics: [String] }
    private static let weakKey = "recall.weakTopics"
    @ObservationIgnored private var weak: WeakTopics?

    public init(study: StudyModel, exams: ExamPlanModel) {
        (self.study, self.exams) = (study, exams)
        (generation, moment) = (study.generation, study.now())
        extra = study.load(Self.extraKey)
        exams.recall = self
    }

    public var schedule: CardSchedule? { study.schedule }
    public var isUnreadable: Bool { schedule == nil }

    /// Follows the clock, and tries again after answers could not be read.
    public func refresh() {
        moment = study.now()
        if study.generation == generation { study.readFactsAgain() }
    }

    /// Depends on the exam calendar, the MCAT date and the logged lessons, so changing one changes it at once. A topic that starts
    /// to need work counts from the next day.
    public var offer: CardSchedule.Offer? { plan?.offer }

    /// The next card of the review, or `nil` when only misses waiting for other cards are left, or nothing.
    public var next: RecallCard? { offer.flatMap { schedule?.next(in: $0, at: moment) } }

    /// Reading the inputs each time also keeps the screens up to date.
    private var plan: Plan? {
        guard let schedule else { return nil }
        let lessons = Self.lessons(study)
        let inputs = Inputs(
            moment: moment, mcat: LocalDay(study.preferences.examDay), exams: exams.exams.map(\.day), extra: extra, lessons: lessons, changes: study.changes,
            isComplete: !exams.mistakes.isUnreadable && exams.sessions?.isUnreadable != true)
        if let saved, saved.inputs == inputs { return saved }
        // An answer never changes the order of today's new cards. A logged lesson or another day does.
        let (order, watchesLessons): (CardOrder, Bool)
        if let saved, saved.inputs.lessons == lessons, weak?.day == moment.localDay.description, saved.inputs.moment.localDay == moment.localDay {
            (order, watchesLessons) = (saved.order, saved.watchesLessons)
        } else {
            (order, watchesLessons) = Self.order(schedule, lessons, weak: weakTopics(schedule))
        }
        let offer = schedule.offer(at: moment, mcat: inputs.mcat, practiceExams: inputs.exams, extra: extra, order: order)
        saved = Plan(inputs: inputs, order: order, watchesLessons: watchesLessons, offer: offer)
        return saved
    }

    /// Logged lessons, by topic and title.
    private static func lessons(_ study: StudyModel) -> [String: String] {
        // Runs many times while a screen is drawn, so it goes through the history and the topics only once.
        let logged = Set(study.history.entries.lazy.filter { $0.observation.body == .exposure }.map(\.observation.topicID))
        let titles = Dictionary(study.curriculum.topics.lazy.filter { logged.contains($0.id) }.map { ($0.id, $0.aliases.first ?? $0.id) }) { first, _ in first }
        return logged.reduce(into: titles) { if $0[$1] == nil { $0[$1] = $1 } }
    }

    /// Today's list, by what was recorded before today. While something cannot be read it is empty and not kept, so it is worked
    /// out as soon as everything can be.
    private func weakTopics(_ schedule: CardSchedule) -> [String] {
        let today = moment.localDay.description
        if let weak, weak.day == today { return weak.topics }
        // The data was erased or replaced. This plan is about to go, and must not write into the new data.
        guard study.generation == generation else { return [] }
        if let kept: WeakTopics = study.load(Self.weakKey), kept.day == today { weak = kept; return kept.topics }
        // The question bank is large, so the loaded one is used wherever there is one.
        let bank = exams.sessions.map { $0.isUnreadable ? nil : $0.bank } ?? (try? study.bankSnapshot()).map { QuestionBank($0, discussed: study.discussed) }
        guard let syllabus = schedule.cards.library?.syllabus, let bank, !exams.mistakes.isUnreadable else { return [] }
        let found = WeakTopics(day: today, topics: TopicStrengths(
            syllabus: syllabus, curriculum: study.curriculum, history: study.history, bank: bank, cards: schedule, mistakes: exams.mistakes.log, discussed: study.discussed, before: moment
        ).needingCards)
        // If this fails, the list still holds until the app closes.
        try? study.store.saveSetting(Self.weakKey, JSONEncoder().encode(found))
        weak = found
        return found.topics
    }

    /// Also says whether there are any cards from logged lessons.
    private static func order(_ schedule: CardSchedule, _ lessons: [String: String], weak: [String]) -> (CardOrder, Bool) {
        let cards = schedule.cards
        guard !lessons.isEmpty || !weak.isEmpty else { return (cards.order, false) }
        let topics = lessons.reduce(into: Set<String>()) { $0.formUnion(cards.library?.syllabus.topics(forLesson: $1.key, title: $1.value) ?? []) }
        return (CardOrder(cards, watched: topics, weak: weak), cards.all.contains { $0.isCore && topics.contains($0.topicID) })
    }

    public var order: CardOrder? { plan?.order }

    /// `reviewDays` for a plan of exams that is not saved yet, without a model.
    public static func reviewDays(_ schedule: CardSchedule, _ study: StudyModel, exams: [LocalDay]) -> [String: Int] {
        // Topics that need work only change which new cards come, not the reviews.
        let (now, order) = (study.now(), order(schedule, lessons(study), weak: []).0)
        let offer = schedule.offer(at: now, mcat: LocalDay(study.preferences.examDay), practiceExams: exams, extra: study.load(extraKey), order: order)
        return schedule.reviewDays(offer, at: now, order: order)
    }

    /// In how many days each review is expected. Coming up counts from this, so it agrees with Today.
    public var reviewDays: [String: Int] {
        guard let schedule, let plan else { return [:] }
        if let days = plan.reviewDays { return days }
        let days = schedule.reviewDays(plan.offer, at: moment, order: plan.order)
        saved?.reviewDays = days
        return days
    }

    /// `nil` without an MCAT date ahead.
    public var forecast: CardForecast? {
        guard let schedule, let plan else { return nil }
        if let forecast = plan.forecast { return forecast }
        let forecast = schedule.forecast(at: moment, mcat: plan.inputs.mcat, practiceExams: plan.inputs.exams, order: plan.order)
        saved?.forecast = .some(forecast)
        return forecast
    }

    // MARK: Wording

    /// - Parameter isStarted: some of it was answered today.
    public func today(isStarted: Bool) -> Today {
        let title = "Today’s review"
        guard let offer else { return Today(title: title, line: Self.unreadableNote) }
        guard offer.count > 0 else {
            let more = moreCount == 0 ? nil : offer.waiting.isEmpty ? "Learn \(moreCount) more today" : "Review \(moreCount) more"
            return Today(title: "No review left today", line: pauseReason ?? nextDue ?? "Nothing else is due.", note: waitingNote, more: more)
        }
        let minutes = "about \(max(1, (offer.seconds + 30) / 60)) min", (due, new) = (offer.due.count, offer.new.count)
        let count = if isStarted { "\(offer.count) left" }
            else if due > 0, new > 0 { "\(due) due and \(new) new, from all your topics" }
            else if due > 0 { "\(due) due" } else { "\(new) new \(new == 1 ? "card" : "cards")" }
        let notes = [pauseReason, waitingNote].compactMap { $0 }
        return Today(
            title: title, line: "\(count) · \(minutes)", note: notes.isEmpty ? nil : notes.joined(separator: " "),
            start: isStarted ? "Continue review" : "Start review")
    }

    public var nextDue: String? {
        reviewDays.values.min().map { days in
            switch days {
            case 0: "The next review is due today."
            case 1: "The next review is due tomorrow."
            default: "The next review is due \(moment.localDay.adding(days: days).friendly)."
            }
        }
    }

    /// Reviews that don't fit today.
    public var waitingNote: String? {
        guard let count = offer?.waiting.count, count > 0 else { return nil }
        // Once, since there can be a thousand of them.
        let days = reviewDays, last = offer?.waiting.compactMap { days[$0] }.max() ?? 1
        return "\(count) more \(last == 1 ? "will wait until tomorrow" : "\(count == 1 ? "is" : "are") spread over the next \(last) days"), the most useful first."
    }

    /// How far the core cards will get, from what she has been doing. It is an estimate, and says so.
    public var planNote: String {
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
        guard !forecast.meetsAll else { return "\(pace), you’ll likely meet every core card by two weeks before your MCAT." }
        let isWeak = plan.map { schedule?.hasWeakCardsLeft($0.order) == true } ?? false
        let first = (isWeak ? "topics that need work, mixed with " : "") + (plan?.watchesLessons == true ? "lessons you’ve logged, then some from every exam section" : "some from every exam section")
        return "\(pace), you’d meet about \(likelyMet(forecast)) of \(forecast.total) core cards by two weeks before your MCAT. The most useful come first: \(first).\(isWeak ? " This number may rise as those topics improve." : "")"
    }

    /// Rounded to tens, but never to fewer than she has met, and never to all.
    private func likelyMet(_ forecast: CardForecast) -> Int {
        let tens = (forecast.met + 5) / 10 * 10
        return forecast.met >= 50 && tens < forecast.total && tens >= schedule?.results.core.correct ?? 0 ? tens : forecast.met
    }

    /// What asking for more means.
    public var moreNote: String { waitingNote.map { $0 + " There’s no need to do them now." } ?? planNote + " Each one you add now comes back for review tomorrow." }

    /// The line under "Coming up".
    public var newSummary: String? {
        guard let offer, offer.new.count + offer.later > 0 else { return nil }
        let new = offer.new.isEmpty ? "No \(offer.introduced > 0 ? "more " : "")new cards today" : "\(offer.new.count) new \(offer.new.count == 1 ? "card" : "cards") today"
        guard offer.later > 0 else { return new + "." }
        if offer.plan.pause != .finalWeeks, let forecast, !forecast.meetsAll {
            // Counts what the estimate counts, not every card that is left.
            let more = likelyMet(forecast) - (schedule?.results.core.correct ?? 0) - (offer.new.count - offer.added)
            return more > 0 ? "\(new), and about \(more) more by two weeks before your MCAT." : new + "."
        }
        return offer.plan.pause == .finalWeeks ? "\(new). \(offer.later) won’t come up before the MCAT unless you ask for more." : "\(new), and \(offer.later) for later."
    }

    /// Why today has no new core cards.
    public var pauseReason: String? {
        switch offer?.plan.pause {
        case .practiceExam: "No new cards today, because you have a practice exam."
        case .dayAfterPracticeExam: "No new cards today, so you can go over yesterday’s practice exam."
        case .finalWeeks: "No new cards in the last two weeks before the MCAT, so you can review."
        // Once she has met some today, there is nothing to explain.
        case nil: offer.map { !$0.waiting.isEmpty && $0.introduced == 0 && $0.later > 0 } == true ? "No new cards today, so you can catch up on reviews." : nil
        }
    }

    /// How many more cards the student can ask for now: reviews that wait, or else new cards.
    public var moreCount: Int { offer.map { min(NewCardPlan.step, $0.waiting.isEmpty ? $0.available : $0.waiting.count) } ?? 0 }

    public func askForMore() {
        guard let schedule, let offer, moreCount > 0, study.generation == generation else { return }
        let more = schedule.more(than: offer, at: moment)
        do { try study.store.saveSetting(Self.extraKey, JSONEncoder().encode(more)) } catch { study.saveFailed = true; return }
        extra = more
        refresh()
    }

    /// Missed today and waiting for other cards.
    public var retries: [RecallCard] {
        let due = Set(offer?.due ?? [])
        return schedule?.waitingForRetry(at: moment).filter { due.contains($0.id) } ?? []
    }

    public var scoredRows: [ResultRow] {
        let results = schedule?.results ?? .init()
        return [
            ResultRow(title: "Core cards started", count: results.core.correct, total: results.core.total),
            ResultRow(title: "Answered right, without help", count: results.typed.correct, total: results.typed.total),
        ]
    }

    /// The student's own word, kept apart from the typed answers.
    public var ratingRows: [ResultRow] {
        let rated = schedule?.results.rated ?? [:], total = rated.values.reduce(0, +)
        return [SelfGrade.matched, .partial, .missed].map { ResultRow(title: $0.title, count: rated[$0] ?? 0, total: total) }
    }

    public func name(of topicID: String) -> String { study.factCards?.syllabus.topics.first { $0.id == topicID }?.name ?? study.title(of: topicID) }

    // MARK: Lists of cards

    /// For a fact in the list of all cards.
    public func listActions(_ card: FactCard) -> [RecallAction] {
        guard let schedule else { return [] }
        func change(_ title: String, _ icon: String?, _ mark: FactMark, _ isOn: Bool) -> RecallAction {
            RecallAction(title: title, icon: icon) { self.set(mark, card.id, isOn) }
        }
        if schedule.has(.flagged, card.id) { return [change("Bring back", nil, .flagged, false)] }
        var actions: [RecallAction] = []
        if schedule.has(.known, card.id) {
            actions.append(change("Bring back", nil, .known, false))
        } else if card.isCore || schedule.isKept(card) {
            actions.append(change("I know this already", "checkmark", .known, true))
        } else if schedule.has(.added, card.id) {
            actions.append(change("Remove from my reviews", "minus", .added, false))
        } else {
            actions.append(change("Add to my reviews", "plus", .added, true))
        }
        if let claim = schedule.claim(on: card.id) {
            actions.append(RecallAction(title: "Undo “I was right”", icon: "arrow.uturn.backward") { _ = self.takeBackClaim(claim.id) })
        }
        return actions + [change("Looks wrong", "flag", .flagged, true)]
    }

    /// `isOn` false takes the mark back.
    public func set(_ mark: FactMark, _ cardID: String, _ isOn: Bool) {
        guard study.generation == generation else { return }
        _ = study.setMark(mark, cardID, isOn)
    }

    /// "I was right", for the answer on screen. The same card can have been answered since, in the other session.
    ///
    /// - Parameter wasAdded: that miss put the card in the reviews. It leaves them again, unless there is a later answer.
    public func claim(_ reviewID: String, wasAdded: Bool) -> Bool {
        guard let review = review(reviewID) else { return false }
        let isLatest = schedule?.record.reviews.last { $0.cardID == review.cardID }?.id == reviewID
        return setClaimed(true, reviewID, with: wasAdded && isLatest ? (.added, review.cardID, nil) : nil)
    }

    /// The answer counts as a miss again. A miss always comes back, so its card returns to the reviews if it had left them.
    public func takeBackClaim(_ reviewID: String) -> Bool {
        guard let schedule, let review = review(reviewID) else { return false }
        let isIn = schedule.has(.added, review.cardID) || schedule.card(review.cardID)?.fact.map { $0.isCore || schedule.isKept($0) } ?? true
        return setClaimed(false, reviewID, with: isIn ? nil : (.added, review.cardID, study.now()))
    }

    private func review(_ id: String) -> FactReview? { schedule?.record.reviews.last { $0.id == id } }

    private func setClaimed(_ isClaimed: Bool, _ reviewID: String, with change: MarkChange?) -> Bool {
        guard study.generation == generation else { return false }
        return study.writeFacts({ try study.store.setClaimed(isClaimed, reviewID, with: change) }, then: {
            _ = $0.setClaimed(isClaimed, reviewID)
            $0.apply(change)
        })
    }
}
