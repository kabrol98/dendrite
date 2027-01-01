import DendriteCore
import Foundation
import Observation

/// "Your week": a few small things to do on each of the next 7 days. The rules are in DendriteCore and docs/learning.md. The plan
/// is worked out once a day, off the main thread, and saved as one setting. What is done comes from the study records.
@MainActor @Observable
final class WeekModel {
    private struct Saved: Codable {
        static let currentVersion = 1
        var version = currentVersion
        /// The exams and the MCAT date it was made for. Changing one changes the plan at once.
        var calendar: [String]
        var plan: WeekPlan
        /// What she skipped or swapped, and the day.
        var skipped: [String: String] = [:]
    }

    struct Notice: Equatable {
        let text: String
        var canUndo = false
    }

    static let key = "week.plan"
    private let study: StudyModel
    private let exams: ExamPlanModel
    private let sessions: PracticeModel
    private let recall: RecallPlan
    private let guided: GuidedLessonShelf
    private let session: RecallSession
    private let generation: Int
    private var saved: Saved?
    /// Before the last skip or swap.
    private var before: Saved?
    private(set) var notice: Notice?
    /// A swap or a check-up is being worked out.
    private(set) var isBusy = false
    @ObservationIgnored private var isUpdating = false

    init(study: StudyModel, exams: ExamPlanModel, sessions: PracticeModel, recall: RecallPlan, guided: GuidedLessonShelf, session: RecallSession) {
        (self.study, self.exams, self.sessions, self.recall, self.guided, self.session) = (study, exams, sessions, recall, guided, session)
        generation = study.generation
        let saved: Saved? = study.load(Self.key)
        self.saved = saved?.version == Saved.currentVersion ? saved : nil
    }

    // MARK: The plan

    /// What a plan depends on besides the day. Exams are in order.
    var calendar: [String] { ["MCAT \(study.preferences.examDay)"] + exams.exams.map { "\($0.day) \($0.name)" } }

    private func isCurrent(_ saved: Saved) -> Bool { saved.plan.days.first?.id == study.now().localDay.description && saved.calendar == calendar }

    /// `nil` until today's is ready, and while saved answers can't be read.
    var plan: WeekPlan? { saved.flatMap { isCurrent($0) ? $0.plan : nil } }
    var isUnreadable: Bool { study.schedule == nil || sessions.isUnreadable || exams.isUnreadable || exams.mistakes.isUnreadable }

    /// Makes today's plan, unless there is one.
    func update() async {
        guard !isUpdating, plan == nil, study.generation == generation else { return }
        isUpdating = true
        defer { isUpdating = false }
        await guided.load()
        recall.refresh()
        // A calendar changed meanwhile asks for one more.
        for _ in 0..<3 where plan == nil && study.generation == generation {
            guard let source = source() else { return }
            let calendar = calendar, plan = await Task.detached(priority: .userInitiated) { source.planner().plan() }.value
            guard study.generation == generation else { return }
            let new = Saved(calendar: calendar, plan: plan, skipped: source.skipped)
            (saved, before, notice) = (new, nil, nil)
            // She did nothing, so a failure isn't reported. The next launch makes the same plan.
            if let data = try? JSONEncoder().encode(new) { try? study.store.saveSetting(Self.key, data) }
        }
    }

    private func source() -> WeekSource? {
        guard !isUnreadable, let schedule = study.schedule, let offer = recall.offer, let order = recall.order, let syllabus else { return nil }
        let now = study.now()
        var source = WeekSource(
            now: now, syllabus: syllabus, curriculum: study.curriculum, history: study.history, bank: sessions.bank, schedule: schedule,
            mistakes: exams.mistakes.log, offer: offer, order: order)
        source.mcat = LocalDay(study.preferences.examDay)
        source.exams = exams.exams.map { .init(name: $0.name, day: $0.day) }
        source.goals = goals.compactMap { goal, place in
            let activity: WeekActivity
            switch place {
            case .topic(let id): activity = .practice(id)
            case .aminoAcids(let exercise): activity = .recall(AminoAcidDeck.topicID, exercise.recall)
            // The daily review and the questions due again hold these already. The two older lessons are on Today.
            case .dueCards, .missedQuestions, .lesson: return nil
            }
            return .init(exam: .init(name: goal.name, day: goal.day), activity: activity)
        }
        source.lessons = guided.lessons.map(WeekSource.Lesson.init)
        // Old entries no longer matter.
        source.skipped = (saved?.skipped ?? [:]).filter { LocalDay($0.value).map { abs(now.localDay.days(since: $0)) < 30 } ?? false }
        return source
    }

    private var syllabus: Syllabus? { study.starter?.syllabus ?? study.factCards?.syllabus }

    /// Goals before the next exam that are still open.
    private var goals: [(exam: PracticeExam, place: GoalPlace)] {
        guard let exam = exams.next else { return [] }
        return exam.activeGoals.compactMap { goal in
            guard let place = goal.check.flatMap({ GoalPlace(rawValue: $0.place) }) else { return nil }
            let progress = exams.progress(of: goal, in: exam)
            return progress.isDone || progress.isClosed || progress.isUnreadable ? nil : (exam, place)
        }
    }

    /// For the daily review and the questions due again, which can be goals too.
    func goalNote(_ place: GoalPlace) -> String? { goals.first { $0.place == place }.map { Self.goalNote($0.exam.name) } }
    static func goalNote(_ exam: String) -> String { "Counts toward your goal before \(exam)." }

    // MARK: What the screens show

    struct Row: Identifiable {
        let item: WeekItem
        let title, detail: String
        let isDone: Bool
        var id: String { item.id }
    }

    /// Goes through today's answers, so read it once per screen update.
    func rows(_ items: [WeekItem]) -> [Row] {
        guard !items.isEmpty else { return [] }
        let work = WeekWork(history: study.history, bank: sessions.bank, schedule: study.schedule, at: study.now())
        return items.map { item in
            let done = work.done(item, study.schedule), isDone = done >= item.target
            return Row(item: item, title: Self.title(item), detail: isDone ? "Done" : [Self.time(item), progress(item, done)].compactMap { $0 }.joined(separator: " · "), isDone: isDone)
        }
    }

    static func title(_ item: WeekItem) -> String {
        switch item.activity {
        case .lesson: "Lesson: \(item.topic)"
        case .practice: "Questions: \(item.topic)"
        case .recall: "Recall: \(item.topic)"
        case .checkUp: "Short check-up"
        }
    }

    static func time(_ item: WeekItem) -> String { item.isInReview ? "Part of your daily review" : minutes(item.seconds) }
    static func minutes(_ seconds: Int) -> String { "About \(max(1, (seconds + 30) / 60)) min" }

    private func progress(_ item: WeekItem, _ done: Int) -> String? {
        // Only one session can be open.
        switch item.activity {
        case .practice(let id): if let open = openSession { return open.topicID == id ? "Open now" : "Finish your open session first" }
        case .checkUp: if let open = openSession { return open.isCheckUp ? "Open now" : "Finish your open session first" }
        case .lesson, .recall: break
        }
        return done > 0 ? "\(done) of \(item.target) done" : nil
    }

    private var openSession: PracticeSession? { sessions.session.flatMap { $0.ended == nil ? $0 : nil } }

    /// Why a day has nothing but the review.
    func emptyText(_ day: WeekDay) -> String {
        switch day.rest {
        case .exam: return "\(day.exam ?? "Practice exam"). Nothing is planned, so you can focus on it."
        case .dayAfterExam: return "Nothing is planned, so you can go over \(day.exam ?? "your practice exam")."
        case .mcat: return "Your MCAT. Nothing is planned."
        case .afterMCAT: return "After your MCAT. Nothing is planned."
        case nil: break
        }
        if day.seconds >= CardSchedule.dailySeconds - 300 { return "Your daily review fills the time." }
        return "Nothing extra."
    }

    /// For a week with nothing in it.
    var emptyWeek: String {
        study.history.entries.isEmpty && sessions.bank.record.uses.isEmpty && study.schedule?.answers.isEmpty != false
            ? "Your week fills in as you practice. Your daily review is a good start."
            : "Nothing needs extra time this week. Your daily review is enough."
    }

    // MARK: Opening

    /// Opens exactly what the item says.
    func open(_ item: WeekItem, _ navigation: Navigation) {
        guard study.generation == generation else { return }
        switch item.activity {
        case .lesson(let id): if let lesson = guided.lesson(on: id) { navigation.open(lesson) }
        case .practice(let id):
            if openSession == nil {
                sessions.closeReport()
                sessions.start(id, .five)
                // Nothing left to ask, as after hiding the last question. The chooser says so.
                if openSession == nil { sessions.suggest(id) }
            }
            navigation.openPractice()
        case .recall(let id, let exercise): openRecall(item, id, exercise, navigation)
        case .checkUp: Task { await startCheckUp(navigation) }
        }
    }

    private func openRecall(_ item: WeekItem, _ id: String, _ exercise: RecallExercise?, _ navigation: Navigation) {
        session.refresh()
        if !(session.isPaused && session.round.topicID == id && session.round.exercise == exercise) {
            guard let schedule = study.schedule else { return }
            let now = study.now(), work = WeekWork(history: study.history, bank: sessions.bank, schedule: schedule, at: now), done = work.done(item, schedule)
            let isFinal = exams.mcatDay.map { (0...NewCardPlan.finalDays).contains($0.days(since: now.localDay)) } ?? false
            session.start(topicID: id, exercise, cards: schedule.weekCards(
                topicID: id, exercise, count: done < item.target ? item.target - done : item.target, at: now, order: recall.order, onlyMet: isFinal))
        }
        if session.isPaused { navigation.openSession(id) } else { navigation.openTopic(id, exercise) }
    }

    // MARK: Skipping and swapping

    private func change(_ new: Saved, _ text: String) {
        guard study.generation == generation else { return }
        do { try study.store.saveSetting(Self.key, JSONEncoder().encode(new)) } catch { study.saveFailed = true; return }
        (before, saved, notice) = (saved, new, Notice(text: text, canUndo: true))
    }

    func skip(_ item: WeekItem) {
        guard var new = saved, isCurrent(new), !isBusy else { return }
        new.plan.remove(item.id)
        new.skipped[item.id] = study.now().localDay.description
        change(new, "Skipped. It won’t be suggested again for \(item.activity == .checkUp ? "a week" : "two weeks").")
    }

    func swap(_ item: WeekItem) async {
        guard let old = saved, isCurrent(old), !isBusy, var source = source() else { return }
        isBusy = true
        defer { isBusy = false }
        source.skipped[item.id] = study.now().localDay.description
        let skipped = source.skipped, plan = old.plan
        let new = await Task.detached(priority: .userInitiated) { [source] in source.planner().swapping(item.id, in: plan) }.value
        // Nothing else changes it while this runs, except a new day, another calendar or a restore.
        guard let current = saved, isCurrent(current), current.plan == plan else { return }
        // It takes the same place on the same day.
        let added = plan.days.indices.lazy.compactMap { day in plan.days[day].items.firstIndex { $0.id == item.id }.flatMap { new?.days[day].items[$0] } }.first
        guard let new, let added else {
            (before, notice) = (nil, Notice(text: "Nothing else fits that day. You can skip it instead."))
            return
        }
        change(Saved(calendar: old.calendar, plan: new, skipped: skipped), "Swapped for “\(Self.title(added))”.")
    }

    func undo() {
        guard let before, isCurrent(before) else { notice = nil; return }
        do { try study.store.saveSetting(Self.key, JSONEncoder().encode(before)) } catch { study.saveFailed = true; return }
        (saved, self.before, notice) = (before, nil, nil)
    }

    /// The page was opened again, so the last notice is old.
    func appeared() { (before, notice) = (nil, nil) }

    // MARK: Check-up

    enum CheckUpState: Equatable {
        /// Started, with this many of its questions answered.
        case open(Int, of: Int)
        /// A session on something else is open, and only one can be.
        case blocked
        case ready
    }

    var checkUpState: CheckUpState {
        guard let open = openSession else { return .ready }
        guard open.isCheckUp else { return .blocked }
        let uses = sessions.bank.uses(in: open.id)
        return .open(uses.count { $0.optionID != nil }, of: uses.count)
    }

    /// The day of the last one that was finished with answers.
    var lastCheckUp: LocalDay? { sessions.bank.record.sessions.last { $0.isCheckUp && $0.ended != nil && !sessions.bank.report(on: $0).items.isEmpty }?.started.localDay }
    /// "Last report" shows only the latest session.
    var canShowResults: Bool { sessions.lastReported?.isCheckUp == true && openSession == nil }

    func showResults(_ navigation: Navigation) {
        sessions.closeReport()
        sessions.showLastReport()
        navigation.openPractice()
    }

    /// Goes on with the open one, or starts a new one.
    func startCheckUp(_ navigation: Navigation) async {
        guard openSession == nil else { navigation.openPractice(); return }
        guard !isBusy, let syllabus, !isUnreadable else { return }
        isBusy = true
        defer { isBusy = false }
        let now = study.now(), bank = sessions.bank, strengths = strengths(syllabus)
        let questions = await Task.detached(priority: .userInitiated) { CheckUp.questions(strengths(), syllabus, bank, at: now) }.value
        guard study.generation == generation, openSession == nil else { return }
        guard !questions.isEmpty else {
            notice = Notice(text: "Every topic with new questions has enough answers, so there is nothing to check.")
            return
        }
        sessions.closeReport()
        sessions.startCheckUp(questions)
        if openSession != nil { navigation.openPractice() }
    }

    private func strengths(_ syllabus: Syllabus) -> @Sendable () -> TopicStrengths { Self.strengths(syllabus, study, sessions.bank, exams.mistakes.log) }

    /// Topic labels from every answer so far, to work out off the main thread.
    static func strengths(_ syllabus: Syllabus, _ study: StudyModel, _ bank: QuestionBank, _ mistakes: MistakeLog) -> @Sendable () -> TopicStrengths {
        let (curriculum, history, schedule) = (study.curriculum, study.history, study.schedule)
        return { TopicStrengths(syllabus: syllabus, curriculum: curriculum, history: history, bank: bank, cards: schedule, mistakes: mistakes) }
    }
}

extension PracticeModel {
    /// What a check-up's answers say about its topics now.
    func checkUpResults(_ report: SessionReport) async -> [CheckUp.Result] {
        guard let syllabus = study.starter?.syllabus ?? study.factCards?.syllabus else { return [] }
        // Exam mistakes never change a label, so they aren't needed here.
        let strengths = WeekModel.strengths(syllabus, study, bank, MistakeLog())
        return await Task.detached(priority: .userInitiated) { CheckUp.results(report, strengths()) }.value
    }
}
