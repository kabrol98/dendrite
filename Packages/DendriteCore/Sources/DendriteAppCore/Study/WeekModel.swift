import DendriteCore
import Foundation
import Observation

/// "Your week": a few small things to do on each of the next 7 days. The rules are in DendriteCore and docs/learning.md. The plan
/// is worked out once a day, off the main thread, and saved as one setting. What is done comes from the study records.
@MainActor @Observable
public final class WeekModel {
    private struct Saved: Codable {
        static let currentVersion = 1
        var version = currentVersion
        /// The exams and the MCAT date it was made for. Changing one changes the plan at once.
        var calendar: [String]
        var plan: WeekPlan
        /// What she skipped or swapped, and the day.
        var skipped: [String: String] = [:]
    }

    public struct Notice: Equatable {
        public let text: String
        public var canUndo = false
    }

    public static let key = "week.plan"
    private let study: StudyModel
    private let exams: ExamPlanModel
    private let sessions: PracticeModel
    private let recall: RecallPlan
    private let guided: GuidedLessonShelf
    private let session: RecallSession
    public let gaps: GapModel
    private let generation: Int
    private var saved: Saved?
    /// What was saved and this version can't read, such as a newer version's. It is set aside before anything is saved over it.
    @ObservationIgnored private var unreadable: Data?
    /// The setting could not be read at all, so nobody knows what is there. Nothing is saved then.
    @ObservationIgnored private var canSave = true
    /// There was one, so what she skipped is forgotten.
    public private(set) var hasReplacedPlan = false
    /// Before the last skip or swap.
    private var before: Saved?
    public private(set) var notice: Notice?
    /// A swap or a check-up is being worked out.
    public private(set) var isBusy = false
    @ObservationIgnored private var isUpdating = false
    /// Until then nobody can tell whether a lesson is gone.
    private var hasLoadedLessons = false
    /// Set where the page was not open yet.
    @ObservationIgnored private var keepsNotice = false

    public init(study: StudyModel, exams: ExamPlanModel, sessions: PracticeModel, recall: RecallPlan, guided: GuidedLessonShelf, session: RecallSession, gaps: GapModel) {
        (self.study, self.exams, self.sessions, self.recall, self.guided, self.session, self.gaps) = (study, exams, sessions, recall, guided, session, gaps)
        generation = study.generation
        do {
            guard let data = try study.store.setting(Self.key) else { return }
            if let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.version == Saved.currentVersion, saved.plan.isSound { self.saved = saved } else { (unreadable, hasReplacedPlan) = (data, true) }
        } catch { canSave = false }
    }

    private func write(_ new: Saved) throws {
        guard canSave else { throw CocoaError(.fileReadUnknown) }
        let data = try JSONEncoder().encode(new)
        if let unreadable {
            try setAside(unreadable)
            self.unreadable = nil
        }
        try study.store.saveSetting(Self.key, data)
    }

    /// In a place of its own, beside any set aside before.
    private func setAside(_ data: Data) throws {
        for number in 1...9 {
            let key = Self.keptKey(number), kept = try study.store.setting(key)
            if kept == data { return }
            if kept == nil { try study.store.saveSetting(key, data); return }
        }
        throw CocoaError(.fileWriteUnknown)
    }
    public static func keptKey(_ number: Int) -> String { "\(key).kept.\(number)" }

    // MARK: The plan

    /// What a plan depends on besides the day. Exams are in order.
    public var calendar: [String] { ["MCAT \(study.preferences.examDay)"] + exams.exams.map { "\($0.day) \($0.name)" } }

    private func isCurrent(_ saved: Saved) -> Bool { saved.plan.days.first?.id == study.now().localDay.description && saved.calendar == calendar }

    /// `nil` until today's is ready, and while saved answers can't be read.
    /// Leaves out what can't be opened any more, and from the later days what she finished today.
    public var plan: WeekPlan? {
        guard let saved, isCurrent(saved) else { return nil }
        var plan = saved.plan
        for item in plan.items + [plan.days[0].extra].compactMap({ $0 }) where !exists(item) { plan.remove(item.id) }
        // Started or finished today, so it isn't ahead of her any more.
        for id in gaps.finishedToday.union([gaps.open?.topicID].compactMap { $0 }) { plan.removeLater(WeekActivity.gap(id).rawValue) }
        // The plan was made without the answers of today, so it can hold a lesson or a check-up that she finished since.
        let later = plan.days.dropFirst().flatMap(\.items), ends = Set(later.compactMap(\.end))
        if !ends.isEmpty {
            let answered = Set(study.history.entries.compactMap { entry in if case .attempt(let attempt) = entry.observation.body, ends.contains(attempt.itemID) { attempt.itemID } else { nil } })
            for item in later where item.end.map(answered.contains) == true { plan.removeLater(item.id) }
        }
        if later.contains(where: { $0.activity == .checkUp }), finishedCheckUpToday { plan.removeLater(WeekActivity.checkUp.rawValue) }
        return plan
    }

    private var finishedCheckUpToday: Bool {
        sessions.bank.record.sessions.contains { $0.isCheckUp && $0.ended.map { study.now().days(since: $0) <= 0 } == true && !sessions.bank.report(on: $0).items.isEmpty }
    }

    /// An update of the app or a hidden question can take away what an item is about.
    private func exists(_ item: WeekItem) -> Bool {
        switch item.activity {
        case .lesson(let id): !hasLoadedLessons || guided.lesson(on: id) != nil
        case .practice(let id): sessions.bank.counts[id] != nil
        case .recall(let id, let exercise): study.schedule?.topicCards(id, exercise).isEmpty == false
        // What she went over, or answers today, can change its label. It stays while there is something to open.
        case .gap(let id): !hasLoadedLessons || gaps.open?.topicID == id || gaps.finishedToday.contains(id) || gaps.canStart(id)
        case .checkUp: true
        }
    }
    public var isUnreadable: Bool { study.schedule == nil || sessions.isUnreadable || exams.isUnreadable || exams.mistakes.isUnreadable }

    /// Makes today's plan, unless there is one.
    public func update() async {
        // While a timed section is open its questions are held, and a plan made then would leave them out all day.
        guard !isUpdating, !isInTimedSection, plan == nil || !hasLoadedLessons, study.generation == generation else { return }
        isUpdating = true
        defer { isUpdating = false }
        await guided.load()
        await gaps.notebook.update()
        hasLoadedLessons = true
        guard plan == nil else { return }
        recall.refresh()
        // A calendar changed meanwhile asks for one more.
        for _ in 0..<3 where plan == nil && study.generation == generation {
            guard let source = source() else { return }
            let calendar = calendar, plan = await Task.detached(priority: .userInitiated) { source.planner().plan() }.value
            guard study.generation == generation, !isInTimedSection else { return }
            let new = Saved(calendar: calendar, plan: plan, skipped: source.skipped)
            (saved, before, notice) = (new, nil, nil)
            // She did nothing, so a failure isn't reported. The next launch makes the same plan.
            try? write(new)
        }
    }

    private func source() -> WeekSource? {
        guard !isUnreadable, let schedule = study.schedule, let offer = recall.offer, let order = recall.order, let syllabus else { return nil }
        let now = study.now()
        var source = WeekSource(
            now: now, syllabus: syllabus, curriculum: study.curriculum, history: study.history, bank: sessions.bank, schedule: schedule,
            mistakes: exams.mistakes.log, offer: offer, order: order, discussed: study.discussed)
        source.mcat = LocalDay(study.preferences.examDay)
        source.exams = exams.exams.map { .init(name: $0.name, day: $0.day) }
        source.goals = goals.compactMap { goal, place, open in
            let activity: WeekActivity
            switch place {
            case .topic(let id): activity = .practice(id)
            case .aminoAcids(let exercise): activity = .recall(AminoAcidDeck.topicID, exercise.recall)
            // The daily review and the questions due again hold these already. The two older lessons are on Today.
            case .dueCards, .missedQuestions, .lesson: return nil
            }
            return .init(exam: .init(name: goal.name, day: goal.day), activity: activity, items: open)
        }
        source.lessons = guided.lessons.map(WeekSource.Lesson.init)
        (source.gaps, source.open, source.hasNote) = (gaps.toPlan, openGap, gaps.notebook.chooseToday())
        source.reports = exams.reports.reports
        // Old entries no longer matter.
        source.skipped = (saved?.skipped ?? [:]).filter { LocalDay($0.value).map { abs(now.localDay.days(since: $0)) < 30 } ?? false }
        return source
    }

    private var syllabus: Syllabus? { study.starter?.syllabus ?? study.factCards?.syllabus }

    /// Goals before the next exam that are still open, with the questions or cards that count towards each.
    private var goals: [(exam: PracticeExam, place: GoalPlace, open: Set<String>)] { goals { _ in true } }
    private func goals(at isWanted: (GoalPlace) -> Bool) -> [(exam: PracticeExam, place: GoalPlace, open: Set<String>)] {
        guard let exam = exams.next else { return [] }
        let record = exams.record
        return exam.activeGoals.compactMap { goal in
            guard let check = goal.check, let place = GoalPlace(rawValue: check.place), isWanted(place), let state = study.goalState(check, before: exam.day, in: record) else { return nil }
            let progress = study.progress(of: goal, before: exam.day, in: record)
            return progress.isDone || progress.isClosed || progress.isUnreadable ? nil : (exam, place, state.open)
        }
    }

    /// For the daily review and the questions due again, when something in them counts towards a goal.
    public func goalNote(_ place: GoalPlace) -> String? {
        guard let goal = goals.first(where: { $0.place == place }) else { return nil }
        let offered: Set<String> = switch place {
        case .dueCards: Set(recall.offer?.due ?? [])
        case .missedQuestions: Set(sessions.bank.reviews(at: study.now()).filter(\.isDue).map(\.question.id))
        case .topic, .aminoAcids, .lesson: []
        }
        return goal.open.isDisjoint(with: offered) ? nil : Self.goalNote(goal.exam.name)
    }
    public static func goalNote(_ exam: String) -> String { "Counts toward your goal before \(exam)." }

    // MARK: What the screens show

    /// Work on a gap that is under way, as an item.
    private var openGap: WeekItem? {
        guard let open = gaps.open else { return nil }
        // By the questions it can still ask.
        let left = Set(open.run.map { Array($0.ids.dropFirst($0.index + ($0.answer == nil ? 0 : 1))) } ?? sessions.bank.unused.filter { $0.topicID == open.topicID }.map(\.id))
        let goal = goals.first { $0.place == .topic(open.topicID) && !$0.open.isDisjoint(with: left) }
        return .init(activity: .gap(open.topicID), topic: open.material.topic, why: open.position + ".", goal: goal?.exam.name, seconds: open.secondsLeft, target: 1, end: nil)
    }

    /// Today's part: what to do, and what is there only if she has time.
    public struct Today {
        public var rows: [Row] = [], extra: [Row] = []
        /// Questions due again that fit, and those that don't.
        public var due = 0, dueIfTime = 0
        /// Passages to read again for them.
        public var passages = 0
        public var hasExtra: Bool { dueIfTime > 0 || !extra.isEmpty }
    }

    /// Goes through today's answers, so read it once per screen update. What nothing asks for any more stays, but only if she has time.
    public func today(_ day: WeekDay) -> Today {
        var today = arranged(day)
        let optional = today.rows.filter { !$0.isNeeded && !$0.isDone }
        today.rows.removeAll { !$0.isNeeded && !$0.isDone }
        today.extra.insert(contentsOf: optional, at: 0)
        return today
    }

    private func arranged(_ day: WeekDay) -> Today {
        let due = dueQuestions, passages = duePassages
        var fits = questionsFit(day)
        guard let open = openGap else {
            return Today(rows: rows(day.items), extra: rows([day.extra].compactMap { $0 }), due: fits ? due : 0, dueIfTime: fits ? 0 : due, passages: passages)
        }
        let row = Row(item: open, title: "Continue: \(open.topic)", goal: open.goal, detail: Self.time(open) + " left", isDone: false, isOpen: true, why: open.why)
        // Nothing is planned on a rest day, but she can still go on.
        guard day.rest == nil else { return Today(extra: [row], due: fits ? due : 0, dueIfTime: fits ? 0 : due, passages: passages) }
        let others = rows(day.items.filter { $0.id != open.id })
        // The open one comes first, whatever the plan says about it. One that was planned has its time there. Any other takes some
        // from the rest, by what it takes as a whole, so nothing moves back while she works on it.
        var (shown, moved) = (others, [Row]())
        if others.count == day.items.count {
            var left = CardSchedule.dailySeconds - day.reviewSeconds - WeekPlanner.gapSeconds - (day.note ?? 0)
            let dueSeconds = WeekPlanner.seconds(questions: due, passages: passages)
            if fits, due > 0 { if dueSeconds <= left { left -= dueSeconds } else { fits = false } }
            (shown, moved) = ([], [])
            for other in others {
                // `today` moves it aside, so it takes no room here.
                if !other.isNeeded, !other.isDone { moved.append(other); continue }
                if shown.count + 1 < WeekPlanner.itemsPerDay, other.item.isInReview || other.item.seconds <= left {
                    shown.append(other)
                    left -= other.item.seconds
                } else { moved.append(other) }
            }
        }
        return Today(rows: [row] + shown, extra: moved, due: fits ? due : 0, dueIfTime: fits ? 0 : due, passages: passages)
    }

    /// The first thing that is planned for today and not done. Not what is there only if she has time.
    public var next: Row? {
        guard !isUnreadable, !isInTimedSection, let day = plan?.days.first else { return nil }
        return today(day).rows.first { !$0.isDone }
    }

    /// The tutor's note that comes back today, if the day has a minute for it.
    public var note: NotebookModel.Today? { plan?.days.first?.note == nil ? nil : gaps.notebook.today }

    /// Otherwise a note the app made itself, which asks for a word or a minute.
    public var suggestion: NotebookModel.Suggestion? { plan?.days.first?.note == nil || note != nil ? nil : gaps.notebook.suggestion }
    public var hasNote: Bool { note != nil || suggestion != nil }

    public struct Row: Identifiable {
        public let item: WeekItem
        public let title: String
        public var goal: String?
        public let detail: String
        public let isDone: Bool
        /// Work on a gap that goes on. It can't be skipped.
        public var isOpen = false
        /// By her records as they are now.
        public var why = ""
        /// False once nothing asks for it any more.
        public var isNeeded = true
        public var id: String { item.id }
    }

    /// Goes through today's answers, so read it once per screen update. They say nothing about a later day.
    public func rows(_ items: [WeekItem], isToday: Bool = true, on day: LocalDay? = nil) -> [Row] {
        guard !items.isEmpty else { return [] }
        let shown = shown(items, on: day ?? study.now().localDay)
        guard isToday else { return zip(items, shown).map { Row(item: $0, title: Self.title($0), goal: $1.goal, detail: Self.time($0), isDone: false, why: $1.why.text, isNeeded: $1.why.isNeeded) } }
        let work = WeekWork(history: study.history, bank: sessions.bank, schedule: study.schedule, gaps: gaps.finishedToday, at: study.now())
        return zip(items, shown).map { item, shown in
            let done = work.done(item, study.schedule), isDone = done >= item.target
            return Row(item: item, title: Self.title(item), goal: shown.goal, detail: isDone ? "Done" : [Self.time(item), progress(item, done)].compactMap { $0 }.joined(separator: " · "), isDone: isDone, why: shown.why.text, isNeeded: shown.why.isNeeded)
        }
    }

    @ObservationIgnored private lazy var lessonTopics = syllabus.map(TopicStrengths.LessonTopics.init)

    /// Why each is there now, by the labels that Progress and the page it opens go by, and the exam of the goal it still counts toward.
    private func shown(_ items: [WeekItem], on day: LocalDay) -> [(why: WeekReasons.Reason, goal: String?)] {
        guard let strengths = gaps.labels, let lessonTopics else { return items.map { (.init(text: $0.why, isNeeded: true), $0.goal) } }
        let now = study.now(), reports = exams.reports.reports
        let reasons = WeekReasons(mistakes: exams.mistakes.log, lessonTopics: lessonTopics, now: now, areas: ReportAreas(reports, on: now.localDay, before: now.localDay))
        // Whatever the plan says: one she brought back today counts again.
        let goals = goals { place in items.contains { Self.counts($0.activity, toward: place) } }
        return items.map { item in
            let goal = goals.first { day < $0.exam.day && Self.counts(item.activity, toward: $0.place) && !$0.open.isDisjoint(with: asks(item.activity, on: day)) }?.exam.name
            // An open one has taken its questions already.
            let canCheck = item.activity == .checkUp && (openSession?.isCheckUp == true || CheckUp.canAsk(strengths, sessions.bank, at: now))
            // A new check-up goes by today's reports, and an open one was chosen before.
            let checks = canCheck && openSession == nil ? CheckUp.area(ReportAreas(reports, on: now.localDay), strengths, sessions.bank, at: now) : nil
            return (reasons.reason(for: item, strengths, goal: goal, canCheck: canCheck, checks: checks), goal)
        }
    }

    /// The questions or cards an activity can still ask.
    private func asks(_ activity: WeekActivity, on day: LocalDay) -> Set<String> {
        switch activity {
        case .gap(let id): return Set(sessions.bank.unused.filter { $0.topicID == id }.map(\.id))
        case .practice(let id):
            let due = sessions.bank.reviews(at: study.now()).filter { $0.isDue && $0.question.passageID == nil }.map(\.question)
            return Set((sessions.bank.unused + due).filter { $0.topicID == id }.map(\.id))
        case .recall(let id, let exercise):
            guard let schedule = study.schedule else { return [] }
            let now = study.now(), isFinal = isFinal(day)
            return Set(schedule.topicCards(id, exercise).filter { !schedule.isHeld($0.id, at: now) && (!isFinal || schedule.isSeen($0.id)) }.map(\.id))
        case .lesson, .checkUp: return []
        }
    }

    /// The last two weeks, without cards she hasn't met.
    private func isFinal(_ day: LocalDay) -> Bool { exams.mcatDay.map { (0...NewCardPlan.finalDays).contains($0.days(since: day)) } ?? false }

    private static func counts(_ activity: WeekActivity, toward place: GoalPlace) -> Bool {
        switch (activity, place) {
        case (.practice(let id), .topic(let goal)), (.gap(let id), .topic(let goal)): id == goal
        case (.recall(AminoAcidDeck.topicID, let exercise), .aminoAcids(let goal)): goal.recall == exercise
        default: false
        }
    }

    public static func title(_ item: WeekItem) -> String {
        switch item.activity {
        case .lesson: "Lesson: \(item.topic)"
        case .practice: "Questions: \(item.topic)"
        case .recall: "Recall: \(item.topic)"
        case .gap: "Work on: \(item.topic)"
        case .checkUp: "Short check-up"
        }
    }

    public static func time(_ item: WeekItem) -> String { item.isInReview ? "Part of your daily review" : minutes(item.seconds) }
    public static func minutes(_ seconds: Int) -> String { "About \(max(1, (seconds + 30) / 60)) min" }

    private func progress(_ item: WeekItem, _ done: Int) -> String? {
        // Only one session can be open.
        switch item.activity {
        case .practice(let id): if let open = openSession { return open.topicID == id ? "Open now" : "Finish your open session first" }
        case .gap: if openSession != nil { return "Finish your open session first" }
        case .checkUp: if let open = openSession { return open.isCheckUp ? "Open now" : "Finish your open session first" }
        case .lesson, .recall: break
        }
        return done > 0 ? "\(done) of \(item.target) done" : nil
    }

    private var openSession: PracticeSession? { sessions.session.flatMap { $0.ended == nil ? $0 : nil } }

    /// Nothing else starts while one is open.
    public var isInTimedSection: Bool { sessions.isInTimedSection }

    /// Questions that can be asked again now. None while a session is open, since only one can be.
    public var dueQuestions: Int { checkUpState == .ready ? sessions.dueCount : 0 }
    /// Otherwise they are there only if she has time. An update of the app can bring back more than the plan counted, and answering
    /// some doesn't move the rest. Those she went over today aren't due any more.
    public func questionsFit(_ today: WeekDay) -> Bool {
        let held = sessions.bank.reviews(at: study.now()).filter(\.isHeld)
        var (questions, passages) = (today.questions - held.count, (today.passages ?? 0) - held.passages)
        // An update can also have withdrawn some that the plan counted.
        let record = sessions.bank.record
        if questions > dueQuestions, !record.withdrawn.isEmpty || record.questions.contains(where: \.isRetired) {
            let due = dueThisMorning
            (questions, passages) = (min(questions, due.count), min(passages, due.passages))
        }
        return today.fits(max(questions, dueQuestions), passages: max(passages, duePassages))
    }
    /// Goes through every answer, so it is worked out once for each change.
    private var dueThisMorning: (count: Int, passages: Int) {
        let now = study.now()
        if let morning, morning.changes == sessions.changes, morning.day == now.localDay { return morning.due }
        let due = sessions.bank.dueThisMorning(at: now)
        morning = (sessions.changes, now.localDay, (due.count, due.passages))
        return (due.count, due.passages)
    }
    @ObservationIgnored private var morning: (changes: Int, day: LocalDay, due: (count: Int, passages: Int))?
    /// Passages to read again for the questions due now.
    private var duePassages: Int { dueQuestions == 0 ? 0 : sessions.bank.reviews(at: study.now()).filter(\.isDue).passages }

    /// "3 questions, 1 passage to read again · about 6 min"
    public static func due(_ questions: Int, passages: Int) -> String {
        "\(TopicCatalog.items(questions, "question"))\(passages == 0 ? "" : ", \(TopicCatalog.items(passages, "passage")) to read again") · \(minutes(WeekPlanner.seconds(questions: questions, passages: passages)).lowercasedFirst)"
    }

    /// Why a day has nothing but the review and the questions due again.
    public func emptyText(_ day: WeekDay) -> String {
        switch day.rest {
        case .exam: return "\(day.exam ?? "Practice exam"). Nothing is planned, so you can focus on it."
        case .dayAfterExam: return "Nothing is planned, so you can go over \(day.exam ?? "your practice exam")."
        case .mcat: return "Your MCAT. Nothing is planned."
        case .afterMCAT: return "After your MCAT. Nothing is planned."
        case nil: break
        }
        // The questions due again can't be started before it is finished, so they aren't listed.
        if openSession != nil { return Self.withOpenSession }
        return dueQuestions > 0 && questionsFit(day) ? "Just your daily review and the questions due again." : "Just your daily review."
    }

    private static let withOpenSession = "Your daily review and your open study session."

    public var laterDays: [WeekDay] { plan?.laterDays(asking: sessions.bank.reviews(at: study.now())) ?? [] }

    /// A later day with nothing to open, in a few words.
    public static func summary(_ day: WeekDay) -> String {
        let questions = day.questions > 0 ? "\(day.questions) \(day.questions == 1 ? "question" : "questions") due again" : nil
        let review = day.reviewSeconds > 0 ? "Daily review" : nil
        if let questions, !day.questionsFit { return [review, "\(questions) if you have time"].compactMap { $0 }.joined(separator: " · ") }
        return review == nil && questions == nil ? "Nothing planned" : [review, questions].compactMap { $0 }.joined(separator: " · ")
    }

    /// What comes before the activities of a later day. Today's misses can fill a day after it was planned.
    public static func load(_ day: WeekDay) -> String? {
        let parts = [day.reviewSeconds > 0 ? "Daily review, \(minutes(day.reviewSeconds).lowercasedFirst)" : nil,
                     day.questions > 0 ? "\(day.questions) \(day.questions == 1 ? "question" : "questions") due again\(day.seconds > CardSchedule.dailySeconds ? " if you have time" : "")" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// True if a timed section is open, which is shown instead.
    private func returnsToSection(_ navigation: Navigation) -> Bool {
        if isInTimedSection { navigation.openTimed() }
        return isInTimedSection
    }

    public func startReview(_ navigation: Navigation) {
        guard !returnsToSection(navigation) else { return }
        sessions.startReview()
        navigation.openPractice()
    }

    /// For a week with nothing in it.
    public var emptyWeek: String {
        if openSession != nil { return Self.withOpenSession }
        return study.history.entries.isEmpty && sessions.bank.record.uses.isEmpty && study.schedule?.answers.isEmpty != false
            ? "Your week fills in as you practice. Your daily review is a good start."
            : "Nothing needs extra time this week. Your daily review is enough."
    }

    // MARK: Opening

    /// Opens exactly what the item says.
    public func open(_ item: WeekItem, _ navigation: Navigation) {
        guard study.generation == generation, !returnsToSection(navigation) else { return }
        switch item.activity {
        case .lesson(let id):
            if let lesson = guided.lesson(on: id) { navigation.open(lesson); return }
            // The app has just opened, and is still reading them.
            Task {
                await guided.load()
                if let lesson = guided.lesson(on: id), study.generation == generation { navigation.open(lesson) }
            }
        case .practice(let id):
            if openSession == nil {
                sessions.closeReport()
                sessions.start(id, .five, isPlanned: true)
                // Nothing left to ask, as after hiding the last question. The chooser says so.
                if openSession == nil { sessions.suggest(id) }
            }
            navigation.openPractice()
        case .recall(let id, let exercise): openRecall(item, id, exercise, navigation)
        case .gap(let id):
            gaps.clearNotice()
            if let open = gaps.open, open.topicID == id {
                navigation.continueGap(open, lesson: guided.lesson(on: id))
            } else if gaps.finishedToday.contains(id) {
                navigation.openTutorTopic(id)
            } else {
                // Shows what would be shared. Nothing is sent from there until she starts.
                navigation.openGapStart(id)
            }
        case .checkUp: Task { await startCheckUp(navigation) }
        }
    }

    private func openRecall(_ item: WeekItem, _ id: String, _ exercise: RecallExercise?, _ navigation: Navigation) {
        session.refresh()
        if !(session.isPaused && session.round.topicID == id && session.round.exercise == exercise) {
            guard let schedule = study.schedule else { return }
            let now = study.now(), work = WeekWork(history: study.history, bank: sessions.bank, schedule: schedule, at: now), done = work.done(item, schedule)
            session.start(topicID: id, exercise, cards: schedule.weekCards(
                topicID: id, exercise, count: done < item.target ? item.target - done : item.target, at: now, order: recall.order, onlyMet: isFinal(now.localDay),
                goal: goals.first { if case .aminoAcids(let goal) = $0.place { goal.recall == exercise } else { false } }?.open ?? []))
        }
        if session.isPaused { navigation.openSession(id) } else { navigation.openTopic(id, exercise) }
    }

    /// Exactly these cards, from a note.
    public func openCards(_ ids: [String], on topicID: String, _ navigation: Navigation) {
        guard study.generation == generation, !returnsToSection(navigation) else { return }
        session.refresh()
        if !(session.isPaused && session.round.topicID == topicID && Set(session.round.cards) == Set(ids)) { session.start(topicID: topicID, cards: ids.compactMap { study.schedule?.card($0) }) }
        if session.isPaused { navigation.openSession(topicID) } else { navigation.openTopic(topicID) }
    }

    // MARK: Skipping and swapping

    private func change(_ new: Saved, _ text: String) {
        guard study.generation == generation else { return }
        do { try write(new) } catch { study.saveFailed = true; return }
        (before, saved, notice) = (saved, new, Notice(text: text, canUndo: true))
    }

    public func skip(_ item: WeekItem) {
        guard var new = saved, isCurrent(new), !isBusy else { return }
        new.plan.remove(item.id)
        new.skipped[item.id] = study.now().localDay.description
        let away = switch item.activity { case .gap: "until tomorrow"; case .checkUp: "for a week"; case .lesson, .practice, .recall: "for two weeks" }
        change(new, "Skipped. It won’t be suggested again \(away).")
    }

    public func swap(_ item: WeekItem) async {
        guard let old = saved, isCurrent(old), !isBusy, var source = source() else { return }
        isBusy = true
        defer { isBusy = false }
        source.skipped[item.id] = study.now().localDay.description
        let skipped = source.skipped, plan = old.plan
        let new = await Task.detached(priority: .userInitiated) { [source] in source.planner().swapping(item.id, in: plan) }.value
        // Nothing else changes it while this runs, except a new day, another calendar or a restore.
        guard let current = saved, isCurrent(current), current.plan == plan else { return }
        // It takes the same place on the same day.
        let added = plan.days[0].extra?.id == item.id ? new?.days[0].extra : plan.days.indices.lazy.compactMap { day in plan.days[day].items.firstIndex { $0.id == item.id }.flatMap { new?.days[day].items[$0] } }.first
        guard let new, let added else {
            (before, notice) = (nil, Notice(text: "Nothing else fits that day. You can skip it instead."))
            return
        }
        change(Saved(calendar: old.calendar, plan: new, skipped: skipped), "Swapped for “\(Self.title(added))”.")
    }

    public func undo() {
        guard let before, isCurrent(before), study.generation == generation else { notice = nil; return }
        do { try write(before) } catch { study.saveFailed = true; return }
        (saved, self.before, notice) = (before, nil, nil)
    }

    /// The page was opened again, so the last notice is old.
    public func appeared() {
        if !keepsNotice { (before, notice) = (nil, nil) }
        keepsNotice = false
    }

    // MARK: Check-up

    public enum CheckUpState: Equatable {
        /// Started, with this many of its questions answered.
        case open(Int, of: Int)
        /// A session on something else is open, and only one can be.
        case blocked
        case ready
    }

    public var checkUpState: CheckUpState {
        guard let open = openSession else { return .ready }
        guard open.isCheckUp else { return .blocked }
        let uses = sessions.bank.uses(in: open.id)
        return .open(uses.count { $0.optionID != nil }, of: uses.count)
    }

    /// The day of the last one that was finished with answers.
    public var lastCheckUp: LocalDay? { sessions.bank.record.sessions.last { $0.isCheckUp && $0.ended != nil && !sessions.bank.report(on: $0).items.isEmpty }.map(\.reportDay) }
    /// "Last report" shows only the latest session.
    public var canShowResults: Bool { sessions.lastReported?.isCheckUp == true && openSession == nil }

    public func showResults(_ navigation: Navigation) {
        sessions.closeReport()
        sessions.showLastReport()
        navigation.openPractice()
    }

    /// Goes on with the open one, or starts a new one.
    public func startCheckUp(_ navigation: Navigation) async {
        guard !returnsToSection(navigation) else { return }
        guard openSession == nil else { navigation.openPractice(); return }
        guard !isBusy, let syllabus, !isUnreadable else { return }
        isBusy = true
        defer { isBusy = false }
        let now = study.now(), bank = sessions.bank, strengths = strengths(syllabus), areas = ReportAreas(exams.reports.reports, on: now.localDay)
        let questions = await Task.detached(priority: .userInitiated) { CheckUp.questions(strengths(), syllabus, bank, at: now, areas: areas) }.value
        // One that started meanwhile can have taken some of these.
        guard study.generation == generation, openSession == nil, !isInTimedSection else { return }
        guard !questions.isEmpty else {
            notice = Notice(text: WeekReasons.nothingToCheck)
            // Only the page shows it.
            if navigation.screen != .week {
                keepsNotice = true
                navigation.openWeek()
            }
            return
        }
        sessions.closeReport()
        sessions.startCheckUp(questions)
        if openSession != nil { navigation.openPractice() }
    }

    private func strengths(_ syllabus: Syllabus) -> @Sendable () -> TopicStrengths { Self.strengths(syllabus, study, sessions.bank, exams.mistakes.log) }

    /// Topic labels from every answer so far, to work out off the main thread.
    public static func strengths(_ syllabus: Syllabus, _ study: StudyModel, _ bank: QuestionBank, _ mistakes: MistakeLog) -> @Sendable () -> TopicStrengths {
        let (curriculum, history, schedule, discussed) = (study.curriculum, study.history, study.schedule, study.discussed)
        return { TopicStrengths(syllabus: syllabus, curriculum: curriculum, history: history, bank: bank, cards: schedule, mistakes: mistakes, discussed: discussed) }
    }
}

extension PracticeModel {
    /// What a check-up's answers say about its topics now.
    public func checkUpResults(_ report: SessionReport) async -> [CheckUp.Result] {
        guard let syllabus = study.starter?.syllabus ?? study.factCards?.syllabus else { return [] }
        // Exam mistakes never change a label, so they aren't needed here.
        let strengths = WeekModel.strengths(syllabus, study, bank, MistakeLog())
        return await Task.detached(priority: .userInitiated) { CheckUp.results(report, strengths()) }.value
    }
}
