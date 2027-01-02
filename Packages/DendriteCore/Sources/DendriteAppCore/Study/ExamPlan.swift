import DendriteCore
import Foundation
import Observation

/// Practice exams and their prep goals, saved as one setting. The MCAT date is not here: it stays in `Preferences.examDay`.
/// Raise `version` when an older app could misread what is saved.
public struct ExamPlan: Codable, Equatable {
    public static let currentVersion = 1
    public var version = currentVersion
    public var exams: [PracticeExam] = []

    public init(version: Int = currentVersion, exams: [PracticeExam] = []) {
        self.version = version
        self.exams = exams
    }
}

public struct PracticeExam: Codable, Equatable, Identifiable {
    public var id = UUID().uuidString
    public var name: String
    @CalendarDay public var day: LocalDay
    public var goals: [PrepGoal] = []

    public init(id: String = UUID().uuidString, name: String, day: LocalDay, goals: [PrepGoal] = []) {
        self.id = id
        self.name = name
        self.day = day
        self.goals = goals
    }

    /// The suggestions still showing, then the student's own.
    public var activeGoals: [PrepGoal] { goals.filter { !$0.isDismissed } }
    /// True once goals have been suggested, even if all were dismissed. They are never suggested twice.
    public var hasSuggestions: Bool { goals.contains { $0.check != nil } }
}

/// One small thing to do before an exam. The text is saved, so it reads the same until the exam.
public struct PrepGoal: Codable, Equatable, Identifiable {
    /// Completes a suggested goal from saved answers.
    public struct Check: Codable, Equatable {
        /// Only answers from this moment on count.
        public var since: Int64
        /// Card or question IDs. For a topic, those new at `since`. Ones added later count too.
        public var items: [String]
        /// How many different items need a right answer.
        public var needed: Int
        /// Finishing a lesson allows hints. Everything else needs an answer without help.
        public var allowsHelp = false
        /// What it is about and where to do it: a `GoalPlace` raw value. Older versions keep one they do not know.
        public var place: String

        public init(since: Int64, items: [String], needed: Int, allowsHelp: Bool = false, place: String) {
            self.since = since
            self.items = items
            self.needed = needed
            self.allowsHelp = allowsHelp
            self.place = place
        }
    }
    public var id = UUID().uuidString
    public var title: String
    public var why = ""
    /// `nil` for the student's own goals, which are ticked by hand.
    public var check: Check?
    /// For a suggested goal, that it was finished once. It then stays finished, whatever is hidden, corrected or moved later, unless `isLowered`.
    public var isTicked = false
    /// Finished with fewer than `needed`, because the rest were out of reach. Until the exam is over it reopens if they can count again, as after Undo.
    public var isLowered: Bool?
    public var isDismissed = false

    public init(
        id: String = UUID().uuidString,
        title: String,
        why: String = "",
        check: Check? = nil,
        isTicked: Bool = false,
        isLowered: Bool? = nil,
        isDismissed: Bool = false
    ) {
        self.id = id
        self.title = title
        self.why = why
        self.check = check
        self.isTicked = isTicked
        self.isLowered = isLowered
        self.isDismissed = isDismissed
    }
}

private extension PrepGoal {
    /// Suggested, and not finished for good.
    var canChange: Bool { check != nil && (!isTicked || isLowered == true) }
}

/// Saves a day as `yyyy-MM-dd`, so travel never moves it. A date that does not exist fails to load.
@propertyWrapper public struct CalendarDay: Codable, Equatable {
    public var wrappedValue: LocalDay
    public init(wrappedValue: LocalDay) { self.wrappedValue = wrappedValue }
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let day = LocalDay(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a calendar day")
        }
        wrappedValue = day
    }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue.description)
    }
}

/// The exam calendar. Every change is saved at once.
@MainActor @Observable
public final class ExamPlanModel {
    public static let key = "exam.plan"
    public static let maximumName = 40, maximumGoal = 80
    /// Goals are suggested once an exam is the next one and this close.
    public static let goalWindow = 14

    public let study: StudyModel
    public let mistakes: MistakeLogModel
    public let scores: ExamScoresModel
    public let reports: ExamReportsModel
    /// What goals are counted from and opened with. Until both are there, the saved answers are read instead.
    public let sessions: PracticeModel?
    /// The review depends on the exam days, so its plan sets this itself.
    @ObservationIgnored public weak var recall: RecallPlan?
    /// Erasing or restoring all data ends this model.
    @ObservationIgnored private let generation: Int
    public private(set) var plan = ExamPlan()
    /// The saved plan is damaged or from a newer version. It is left alone until the student starts a new one.
    public private(set) var isUnreadable = false
    /// Something the student did could not be saved. The exam sheet shows it, since the app's own alert would close the sheet.
    public var saveFailed = false
    /// Updated by `refresh`, so an open screen moves on at midnight or after travel.
    public private(set) var today: LocalDay

    public init(study: StudyModel, sessions: PracticeModel? = nil) {
        (self.study, self.sessions) = (study, sessions)
        mistakes = MistakeLogModel(study: study)
        scores = ExamScoresModel(study: study)
        reports = ExamReportsModel(study: study)
        generation = study.generation
        today = study.now().localDay
        read()
        study.onAnswer = { [weak self] in self?.noteFinished() }
        refresh()
    }

    private func read() {
        do {
            if let data = try study.store.setting(Self.key) {
                struct Header: Decodable { let version: Int }
                let decoder = JSONDecoder()
                guard try decoder.decode(Header.self, from: data).version == ExamPlan.currentVersion else { isUnreadable = true; return }
                plan = try decoder.decode(ExamPlan.self, from: data)
            }
            isUnreadable = false
        } catch {
            isUnreadable = true
        }
    }

    // MARK: Dates

    /// By day. Exams on the same day keep the order they were added in.
    public var exams: [PracticeExam] {
        plan.exams.enumerated().sorted { ($0.element.day, $0.offset) < ($1.element.day, $1.offset) }.map(\.element)
    }
    /// An exam stays next through its own day.
    public var next: PracticeExam? { exams.first { $0.day >= today } }
    public var later: [PracticeExam] { Array(exams.filter { $0.day >= today }.dropFirst()) }
    /// Latest first.
    public var past: [PracticeExam] { exams.filter { $0.day < today }.reversed() }
    public func exam(_ id: String) -> PracticeExam? { plan.exams.first { $0.id == id } }

    /// An exam so close before this one that every day between them is without new goals, so this one never gets any.
    public func examJustBefore(_ exam: PracticeExam) -> PracticeExam? {
        exams.prefix { $0.id != exam.id }.last.flatMap { exam.day.days(since: $0.day) <= 2 ? $0 : nil }
    }

    public var mcatDay: LocalDay? { LocalDay(study.preferences.examDay) }
    public func moveMCAT(to day: LocalDay) {
        let old = study.preferences
        study.setExamDay(day)
        guard study.saveFailed else { return }
        study.update { $0 = old }
        (study.saveFailed, saveFailed) = (false, true)
    }

    /// "10 days left", or `nil` once the day has passed.
    public func countdown(to day: LocalDay) -> String? {
        switch day.days(since: today) {
        case ..<0: nil
        case 0: "Today"
        case 1: "Tomorrow"
        case let days: "\(days) days left"
        }
    }

    /// Things to check about a day. None of them blocks saving it.
    public func notices(for day: LocalDay, except id: String? = nil) -> [String] {
        var notices: [String] = []
        if let mcat = mcatDay, day >= mcat {
            notices.append(day == mcat ? "This is the day of your MCAT." : "This is after your MCAT on \(mcat.friendly).")
        }
        let others = exams.filter { $0.day == day && $0.id != id }.map(\.name)
        if !others.isEmpty { notices.append("Same day as \(others.formatted(.list(type: .and))).") }
        return notices
    }

    // MARK: Suggestions for the next entry

    /// A week after the last exam, or two if the last two were two weeks apart. The first is a Saturday.
    public var suggestedDay: LocalDay {
        let days = exams.map(\.day)
        guard let last = days.last else {
            // 1970-01-03 was a Saturday.
            let sinceSaturday = today.days(since: LocalDay("1970-01-03")!) % 7
            return today.adding(days: 7 - sinceSaturday)
        }
        let gap = days.count > 1 ? last.days(since: days[days.count - 2]) : 7
        return last.adding(days: gap == 14 ? 14 : 7)
    }

    /// Counts on from the last exam's name: "Exam 4" is followed by "Exam 5".
    public var suggestedName: String {
        guard let name = exams.last?.name else { return "Practice exam 1" }
        let digits = String(name.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
        guard let number = Int(digits), number < 1000 else { return "Practice exam \(plan.exams.count + 1)" }
        return name.dropLast(digits.count) + "\(number + 1)"
    }

    // MARK: Editing

    @discardableResult
    public func add(_ name: String, on day: LocalDay) -> Bool {
        commit { $0.exams.append(PracticeExam(name: Self.clean(name, Self.maximumName) ?? "Practice exam", day: day)) }
    }

    /// A blank name keeps the old one.
    public func rename(_ id: String, _ name: String) {
        if let exam = exam(id) { change(id, name, exam.day) }
    }
    public func move(_ id: String, to day: LocalDay) { edit(id) { $0.day = day } }
    @discardableResult
    public func change(_ id: String, _ name: String, _ day: LocalDay) -> Bool {
        edit(id) { ($0.name, $0.day) = (Self.clean(name, Self.maximumName) ?? $0.name, day) }
    }
    /// Whether the exam is saved with this name and day.
    public func isSaved(_ id: String, _ name: String, _ day: LocalDay) -> Bool {
        exam(id).map { $0.day == day && $0.name == Self.clean(name, Self.maximumName) ?? $0.name } ?? true
    }
    /// Its scores, imported report and goals go with it. Its logged mistakes stay.
    @discardableResult
    public func delete(_ id: String) -> Bool {
        guard let changes = try? scores.changes(removing: id) + reports.changes(removing: id),
              commit({ $0.exams.removeAll { $0.id == id } }, with: changes, saved: { scores.removed(id); reports.removed(id) }) else { return false }
        return true
    }

    @discardableResult
    public func addGoal(_ title: String, to id: String) -> Bool {
        guard let title = Self.clean(title, Self.maximumGoal) else { return true }
        return edit(id) { $0.goals.append(PrepGoal(title: title)) }
    }
    /// Only the student's own goals can be reworded, ticked or deleted. False if it could not be saved.
    @discardableResult
    public func renameGoal(_ goalID: String, in id: String, _ title: String) -> Bool {
        guard let title = Self.clean(title, Self.maximumGoal) else { return true }
        return editGoal(goalID, in: id) { if $0.check == nil { $0.title = title } }
    }
    public func toggleGoal(_ goalID: String, in id: String) { editGoal(goalID, in: id) { if $0.check == nil { $0.isTicked.toggle() } } }
    public func deleteGoal(_ goalID: String, in id: String) { edit(id) { $0.goals.removeAll { $0.id == goalID && $0.check == nil } } }
    public func dismissGoal(_ goalID: String, in id: String) { editGoal(goalID, in: id) { if $0.check != nil { $0.isDismissed = true } } }
    public func bringBackGoals(in id: String) { edit(id) { for index in $0.goals.indices { $0.goals[index].isDismissed = false } } }

    /// Replaces a plan that is damaged. The student has confirmed it. If it can be read after all, it stays.
    public func startNewPlan() {
        guard isUnreadable, study.generation == generation else { return }
        refresh()
        guard isUnreadable else { return }
        // While nothing can be read, nobody can tell if the plan is damaged, or which unfinished entries go with it.
        do { _ = try study.store.setting(Self.key) } catch { return saveFailed = true }
        guard !mistakes.isUnreadable, scores.hasReadDrafts else { return saveFailed = true }
        isUnreadable = false
        if !commit({ _ in }, always: true) { isUnreadable = true }
    }

    private static func clean(_ text: String, _ limit: Int) -> String? {
        let clean = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? nil : String(clean.prefix(limit))
    }

    @discardableResult
    private func edit(_ id: String, _ change: (inout PracticeExam) -> Void) -> Bool {
        commit { plan in if let index = plan.exams.firstIndex(where: { $0.id == id }) { change(&plan.exams[index]) } }
    }
    @discardableResult
    private func editGoal(_ goalID: String, in id: String, _ change: (inout PrepGoal) -> Void) -> Bool {
        edit(id) { exam in if let index = exam.goals.firstIndex(where: { $0.id == goalID }) { change(&exam.goals[index]) } }
    }

    /// Moves on when an exam has passed, and sets the next one's goals. The student did nothing, so a failure is not reported:
    /// it is tried again next time.
    public func refresh() {
        // A read can fail once and work the next time.
        if isUnreadable, study.generation == generation { read() }
        mistakes.refresh()
        scores.refresh()
        reports.refresh()
        commit({ _ in }, reports: false)
    }

    /// Saves first, so a failed save changes nothing on screen either.
    @discardableResult
    private func commit(_ change: (inout ExamPlan) -> Void, always: Bool = false, reports: Bool = true, with others: [SettingChange] = [], saved: () -> Void = {}) -> Bool {
        guard study.generation == generation else { return false }
        if today != study.now().localDay { today = study.now().localDay }
        guard !isUnreadable else { return false }
        var updated = plan
        // Before the change too, since moving the exam can leave answers out.
        finishGoals(in: &updated)
        change(&updated)
        finishGoals(in: &updated)
        setGoals(in: &updated)
        // Never after a failed save: a damaged plan would then still be there, and the entries for its exams gone.
        func keepUp() {
            mistakes.keepUp(with: plan.exams)
            scores.keepUp(with: plan.exams)
            self.reports.keepUp(with: plan.exams)
        }
        guard always || updated != plan else { keepUp(); return true }
        do { try study.store.saveSettings([(Self.key, JSONEncoder().encode(updated))] + others) } catch {
            if reports { saveFailed = true }
            return false
        }
        plan = updated
        // Before the names are copied below, or that would save what was just deleted again.
        saved()
        keepUp()
        return true
    }

    // MARK: Goals

    /// A practice exam day or the day after one. No goals are made then, and none that adds new work can be opened.
    public var isRestDay: Bool { Self.isRestDay(today, plan.exams) }
    private static func isRestDay(_ day: LocalDay, _ exams: [PracticeExam]) -> Bool { exams.contains { (0...1).contains(day.days(since: $0.day)) } }

    /// The answers on screen, or else the saved ones.
    public var record: GoalRecord {
        guard let sessions, !sessions.isUnreadable, let schedule = study.schedule else { return study.goalRecord() }
        return GoalRecord(bank: sessions.bank, schedule: schedule)
    }

    /// Notes each goal that is finished now. One finished with all it first asked for is never looked at again.
    private func finishGoals(in plan: inout ExamPlan) {
        for index in plan.exams.indices where plan.exams[index].day >= today && plan.exams[index].goals.contains(where: \.canChange) {
            let (day, record) = (plan.exams[index].day, record)
            for goal in plan.exams[index].goals.indices where plan.exams[index].goals[goal].canChange {
                let progress = study.progress(of: plan.exams[index].goals[goal], before: day, in: record)
                guard !progress.isUnreadable else { continue }
                plan.exams[index].goals[goal].isTicked = progress.isDone
                plan.exams[index].goals[goal].isLowered = progress.isDone && progress.done < progress.needed ? true : nil
            }
        }
    }

    /// After each answer. If it cannot be saved, the next answer or `refresh` tries again.
    private func noteFinished() {
        guard study.generation == generation, !isUnreadable else { return }
        var updated = plan
        finishGoals(in: &updated)
        guard updated != plan, let data = try? JSONEncoder().encode(updated), (try? study.store.saveSetting(Self.key, data)) != nil else { return }
        plan = updated
    }

    /// Suggests goals for the next exam once. They then stay as they are, whatever the history does.
    private func setGoals(in plan: inout ExamPlan) {
        let upcoming = plan.exams.indices.filter { plan.exams[$0].day >= today }
        let next = upcoming.min { (plan.exams[$0].day, $0) < (plan.exams[$1].day, $1) }
        // An earlier exam was added or moved in front. Goals nobody has touched are set again when this one's turn comes.
        for index in upcoming where index != next && plan.exams[index].hasSuggestions {
            let suggested = plan.exams[index].goals.filter { $0.check != nil }
            guard !suggested.contains(where: { $0.isDismissed || $0.isTicked }) else { continue }
            let progress = suggested.map { study.progress(of: $0, before: plan.exams[index].day, in: record) }
            // Without the answers nobody can tell.
            if progress.allSatisfy({ $0.done == 0 && !$0.isUnreadable }) {
                plan.exams[index].goals.removeAll { $0.check != nil }
            }
        }
        guard let next, !plan.exams[next].hasSuggestions, plan.exams[next].day.days(since: today) <= Self.goalWindow,
              !Self.isRestDay(today, plan.exams) else { return }
        plan.exams[next].goals = study.suggestedGoals(from: record, before: plan.exams[next].day, exams: plan.exams.map(\.day)) + plan.exams[next].goals
    }

    public func progress(of goal: PrepGoal, in exam: PracticeExam) -> StudyModel.GoalProgress {
        goal.check == nil ? study.progress(of: goal, before: exam.day) : study.progress(of: goal, before: exam.day, in: record)
    }

    /// Leaves out goals with nothing left to answer, and those that cannot be counted now.
    public func goalCount(_ exam: PracticeExam) -> (done: Int, total: Int) {
        let goals = exam.activeGoals.map { progress(of: $0, in: exam) }.filter { !$0.isClosed && ($0.isDone || !$0.isUnreadable) }
        return (goals.count(where: \.isDone), goals.count)
    }
}

/// An open exam. Its name and day are saved with each change. If that fails they stay as entered, to try again.
@MainActor @Observable
public final class ExamEditor {
    private let plan: ExamPlanModel
    private let id: String
    public var name: String {
        didSet {
            if name.count > ExamPlanModel.maximumName { name = String(name.prefix(ExamPlanModel.maximumName)) }
            if name != oldValue { save() }
        }
    }
    public var day: LocalDay { didSet { if day != oldValue { save() } } }

    public init(_ plan: ExamPlanModel, id: String) {
        (self.plan, self.id) = (plan, id)
        let exam = plan.exam(id)
        (name, day) = (exam?.name ?? "", exam?.day ?? plan.today)
    }

    public var isSaved: Bool { plan.isSaved(id, name, day) }
    public func save() { plan.change(id, name, day) }
}
