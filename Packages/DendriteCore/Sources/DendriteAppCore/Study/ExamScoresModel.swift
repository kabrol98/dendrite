import DendriteCore
import Foundation
import Observation

extension ReportSubject {
    public var title: String {
        switch self {
        case .biology: "Biology"
        case .biochemistry: "Biochemistry"
        case .generalChemistry: "General chemistry"
        case .organicChemistry: "Organic chemistry"
        case .physics: "Physics"
        case .psychology: "Psychology"
        case .sociology: "Sociology"
        }
    }
}

/// An exam's scores as typed, so an unfinished entry looks the same when she comes back to it.
public struct ScoreDraft: Codable, Equatable {
    /// By raw value. An empty field has no entry.
    private var sections: [String: String] = [:]
    private var right: [String: String] = [:]
    private var total: [String: String] = [:]

    public init() {}
    public init(_ result: ExamResult) {
        for (section, score) in result.sections { self[section] = "\(score)" }
        for (subject, count) in result.subjects { (self[right: subject], self[total: subject]) = ("\(count.right)", "\(count.total)") }
    }

    public subscript(section: ExamSection) -> String {
        get { sections[section.rawValue] ?? "" }
        set { sections[section.rawValue] = Self.digits(newValue) }
    }
    public subscript(right subject: ReportSubject) -> String {
        get { right[subject.rawValue] ?? "" }
        set { right[subject.rawValue] = Self.digits(newValue) }
    }
    public subscript(total subject: ReportSubject) -> String {
        get { total[subject.rawValue] ?? "" }
        set { total[subject.rawValue] = Self.digits(newValue) }
    }

    /// Three at most. `nil` for none.
    private static func digits(_ text: String) -> String? {
        let digits = text.compactMap(\.wholeNumberValue).filter { $0 < 10 }.prefix(3).map(String.init).joined()
        return digits.isEmpty ? nil : digits
    }

    private func score(_ section: ExamSection) -> Int? { Int(self[section]).flatMap { ExamResult.scoreRange.contains($0) ? $0 : nil } }
    private func count(_ subject: ReportSubject) -> ExamResult.Count? {
        guard let right = Int(self[right: subject]), let total = Int(self[total: subject]) else { return nil }
        let count = ExamResult.Count(right: right, total: total)
        return count.isValid ? count : nil
    }

    /// Why a field can't be saved. While she is still typing in it, only what more typing can't fix.
    public func problem(_ section: ExamSection, isTyping: Bool) -> String? {
        let text = self[section]
        guard !text.isEmpty, score(section) == nil, !isTyping || text.count == 3 else { return nil }
        return "A section score is from \(ExamResult.scoreRange.lowerBound) to \(ExamResult.scoreRange.upperBound)."
    }
    public func problem(_ subject: ReportSubject, isTyping: Bool) -> String? {
        let (right, total) = (self[right: subject], self[total: subject])
        guard !(right.isEmpty && total.isEmpty), count(subject) == nil, !isTyping else { return nil }
        if right.isEmpty || total.isEmpty { return "Enter both numbers, or leave both empty." }
        return Int(total) == 0 ? "The total has to be at least 1." : "The number right can’t be more than the total."
    }

    public var isValid: Bool {
        ExamSection.allCases.allSatisfy { problem($0, isTyping: false) == nil } && ReportSubject.allCases.allSatisfy { problem($0, isTyping: false) == nil }
    }
    public var hasSubjects: Bool { !right.isEmpty || !total.isEmpty }
    /// What can be used so far.
    public func result(on exam: LoggedExam) -> ExamResult {
        ExamResult(
            exam: exam, sections: Dictionary(uniqueKeysWithValues: ExamSection.allCases.compactMap { section in score(section).map { (section, $0) } }),
            subjects: Dictionary(uniqueKeysWithValues: ReportSubject.allCases.compactMap { subject in count(subject).map { (subject, $0) } }))
    }
}

/// The scores she entered for practice exams. They are only shown: nothing else in the app reads them, no request to ChatGPT holds them,
/// and `SharedProgress` has no field for them.
@MainActor @Observable
public final class ExamScoresModel {
    public static let draftsKey = "exam.scoreDrafts"

    private let study: StudyModel
    /// Erasing or restoring all data ends this model.
    @ObservationIgnored private let generation: Int
    public private(set) var scores = ExamScores()
    /// The scores are damaged or from a newer version, or nothing could be read just now. They are left alone until she starts over,
    /// and nothing is saved until then.
    public private(set) var isUnreadable = false
    /// Unfinished entries by exam.
    private var drafts: [String: ScoreDraft] = [:]
    /// The drafts as saved, or `nil` until they could be read. Only the ones that change are written over, so what this version can't
    /// read stays.
    @ObservationIgnored private var savedDrafts: [String: Any]?

    public init(study: StudyModel) {
        self.study = study
        generation = study.generation
        read()
    }

    private func read() {
        do {
            let (setting, unfinished) = (try study.store.setting(ExamScores.key), try study.store.setting(Self.draftsKey))
            // Every version writes an object here. Anything else is damage with nothing to recover.
            let saved = unfinished.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            savedDrafts = saved
            drafts = saved.compactMapValues { value in
                guard let value = value as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
                return try? JSONDecoder().decode(ScoreDraft.self, from: data)
            }
            scores = try setting.map { try ExamScores($0) } ?? ExamScores()
            isUnreadable = false
        } catch { isUnreadable = true }
    }

    /// A read can fail once and work the next time.
    public func refresh() { if isUnreadable, study.generation == generation { read() } }

    public func result(_ examID: String) -> ExamResult? { scores.result(of: examID) }

    /// False if it could not be saved. Then nothing changed.
    public func save(_ result: ExamResult, with others: [SettingChange] = []) -> Bool {
        guard result.isValid else { return false }
        var updated = scores
        updated.save(result)
        return write(updated, clearing: result.id, with: others)
    }

    /// With what has to go in the same step, such as the imported report.
    public func delete(_ examID: String, with others: [SettingChange] = []) -> Bool {
        var updated = scores
        updated.delete(examID)
        return write(updated, clearing: examID, with: others)
    }

    /// Replaces scores that can't be read. She has confirmed it. If they can be read after all, they stay.
    public func startOver() -> Bool {
        guard isUnreadable, study.generation == generation else { return false }
        savedDrafts = nil
        read()
        guard isUnreadable else { return true }
        // Without the drafts nothing at all could be read, so nobody can tell if the scores are damaged.
        guard savedDrafts != nil, (try? study.store.saveSetting(ExamScores.key, nil)) != nil else { return false }
        (scores, isUnreadable) = (ExamScores(), false)
        return true
    }

    /// Her entry and the draft it came from are saved together.
    private func write(_ updated: ExamScores, clearing examID: String, with others: [SettingChange] = []) -> Bool {
        guard study.generation == generation, !isUnreadable, var left = savedDrafts else { return false }
        left[examID] = nil
        do { try study.store.saveSettings([Self.change(updated), Self.change(left)] + others) } catch { return false }
        (scores, savedDrafts, drafts[examID]) = (updated, left, nil)
        return true
    }

    /// What she typed and hasn't saved, without what an imported report has. `nil` if nothing of it is left. `result` is what will be saved.
    private func rest(of typed: ScoreDraft, after result: ExamResult, _ report: ExamResult) -> ScoreDraft? {
        let saved = ScoreDraft(result)
        var rest = typed
        for section in report.sections.keys { rest[section] = saved[section] }
        for subject in report.subjects.keys { (rest[right: subject], rest[total: subject]) = (saved[right: subject], saved[total: subject]) }
        return rest == saved ? nil : rest
    }
    private static func object(_ draft: ScoreDraft) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) }

    /// What to save together with an imported report, whose own scores are `report`. `saved` follows once it is.
    func changes(saving result: ExamResult, from report: ExamResult) throws -> [SettingChange] {
        guard !isUnreadable, var left = savedDrafts else { throw CocoaError(.fileReadUnknown) }
        var updated = scores
        updated.save(result)
        // An entry that this version can't read stays as it is.
        if let typed = drafts[result.id] { left[result.id] = try rest(of: typed, after: result, report).map(Self.object) }
        return [try Self.change(updated), try Self.change(left)]
    }
    func saved(_ result: ExamResult, from report: ExamResult) {
        scores.save(result)
        guard let typed = drafts[result.id] else { return }
        let rest = rest(of: typed, after: result, report)
        drafts[result.id] = rest
        savedDrafts?[result.id] = rest.flatMap { try? Self.object($0) }
    }

    private static func change(_ scores: ExamScores) throws -> SettingChange { (ExamScores.key, scores.results.isEmpty ? nil : try scores.data()) }
    private static func change(_ drafts: [String: Any]) throws -> SettingChange { (draftsKey, drafts.isEmpty ? nil : try JSONSerialization.data(withJSONObject: drafts)) }

    // MARK: Drafts

    public func draft(_ examID: String) -> ScoreDraft? { drafts[examID] }
    /// Also one that this version can't read, since deleting the exam takes it along.
    public func hasDraft(_ examID: String) -> Bool { drafts[examID] != nil || savedDrafts?[examID] != nil }
    /// False while the drafts could not be read, so there may be some.
    public var hasReadDrafts: Bool { savedDrafts != nil }
    /// An entry for an exam without scores. It goes with the plan, while a change to saved scores stays with them.
    public var hasNewDraft: Bool { savedDrafts?.keys.contains { result($0) == nil } ?? false }

    /// Keeps an unfinished entry through a closed app. `nil` clears it.
    public func keep(_ draft: ScoreDraft?, for examID: String) -> Bool {
        guard study.generation == generation, !isUnreadable, var updated = savedDrafts else { return false }
        guard draft != drafts[examID] else { return true }
        do {
            updated[examID] = try draft.map(Self.object)
            try study.store.saveSettings([Self.change(updated)])
        } catch { return false }
        (savedDrafts, drafts[examID]) = (updated, draft)
        return true
    }

    // MARK: Following the plan

    /// What to save together with deleting an exam, so that both go or neither does.
    public func changes(removing examID: String) throws -> [SettingChange] {
        var (updated, left) = (scores, savedDrafts ?? [:])
        updated.delete(examID)
        let hadDraft = left.removeValue(forKey: examID) != nil
        return (isUnreadable || updated == scores ? [] : [try Self.change(updated)]) + (hadDraft ? [try Self.change(left)] : [])
    }
    public func removed(_ examID: String) {
        scores.delete(examID)
        drafts[examID] = nil
        savedDrafts?[examID] = nil
    }

    /// Copies an exam's new name or day, and clears entries started for exams that are gone. Tried again each time the plan is refreshed.
    public func keepUp(with exams: [PracticeExam]) {
        guard study.generation == generation, !isUnreadable, let saved = savedDrafts else { return }
        let known = Set(exams.map(\.id)), left = saved.filter { known.contains($0.key) || result($0.key) != nil }
        if left.count != saved.count, let change = try? Self.change(left), (try? study.store.saveSettings([change])) != nil {
            (savedDrafts, drafts) = (left, drafts.filter { left[$0.key] != nil })
        }
        var updated = scores
        for exam in exams { updated.update(LoggedExam(id: exam.id, name: exam.name, day: exam.day)) }
        if updated != scores, let change = try? Self.change(updated), (try? study.store.saveSettings([change])) != nil { scores = updated }
    }
}

extension ExamPlanModel {
    /// From the exam's own day. Scores already entered stay open to change if the exam is moved.
    public func canEnterScores(_ exam: PracticeExam) -> Bool { !scores.isUnreadable && (exam.day <= today || scores.result(exam.id) != nil) }

    /// The exam as it is now, or as it was when its scores were entered.
    public func scoredExam(_ id: String) -> LoggedExam? { exam(id).map { LoggedExam(id: $0.id, name: $0.name, day: $0.day) } ?? scores.result(id)?.exam ?? reports.report(id)?.exam }

    /// What deleting an exam takes along.
    public func deleteWarning(_ id: String) -> String {
        (scores.result(id) == nil ? "Its goals are deleted too." : "The scores you entered for it are deleted too, and so are its goals. This can’t be undone.")
            + (reports.report(id) == nil ? "" : " The score report you imported for it is deleted too.")
            + " Your answers stay in your history."
            + (reports.isUnreadable ? " Your imported reports can’t be read, so they are left as they are." : "")
            + (scores.isUnreadable ? " Your saved scores can’t be read, so they are left as they are." : "")
            + (scores.hasDraft(id) ? " The scores you started entering are deleted." : "")
            + (mistakes.draft(for: id) == nil ? "" : " The missed question you started is deleted.")
            + (mistakes.count(id) > 0 || mistakes.isUnreadable ? " The mistakes you logged are kept, and stay listed under Practice exams." : "")
    }

    /// What replacing a plan that can't be read takes along.
    public var newPlanWarning: String {
        "This deletes the saved exams and goals\(mistakes.hasNewDraft ? ", and any missed question you started" : "")\(scores.hasNewDraft ? ", and any scores you started entering" : ""). Your study history, logged mistakes, scores and imported reports stay."
    }

    /// What to call entering scores that she has started and not saved.
    public func unfinishedScores(_ exam: PracticeExam) -> String? { scores.draft(exam.id) == nil ? nil : "Finish your scores from \(exam.name)" }

    /// The latest exam taken, if it has no scores yet.
    public var examToScore: PracticeExam? { exams.last { $0.day <= today }.flatMap { canEnterScores($0) && scores.result($0.id) == nil ? $0 : nil } }
}

/// One exam's open entry. What is typed is kept until it is saved or discarded.
@MainActor @Observable
public final class ScoreEditor: Identifiable {
    public enum Problem {
        case save, delete, discard
        public var title: String {
            switch self {
            case .save: "That could not be saved"
            case .delete: "That could not be deleted"
            case .discard: "That could not be discarded"
            }
        }
    }
    public let scores: ExamScoresModel
    private let reports: ExamReportsModel
    public let exam: LoggedExam
    public let original: ExamResult?
    public var draft: ScoreDraft { didSet { if draft != oldValue, !isFinished { isKept = scores.keep(hasUnsaved ? draft : nil, for: exam.id) } } }
    /// False while the entry could not be kept, so closing the app would lose it.
    public private(set) var isKept = true
    /// Set when saving or deleting failed. What was typed is still there.
    public var problem: Problem?
    @ObservationIgnored private var isFinished = false

    /// `nil` for an exam that is gone.
    public init?(_ plan: ExamPlanModel, examID: String) {
        guard let exam = plan.scoredExam(examID) else { return nil }
        (scores, reports, self.exam, original) = (plan.scores, plan.reports, exam, plan.scores.result(examID))
        draft = plan.scores.draft(examID) ?? original.map(ScoreDraft.init) ?? ScoreDraft()
    }

    private var result: ExamResult { draft.result(on: exam) }
    public var hasUnsaved: Bool { draft != original.map(ScoreDraft.init) ?? ScoreDraft() }
    public var canSave: Bool { hasUnsaved && draft.isValid && result.isValid }

    /// The total, or what it waits for.
    public var totalText: String { result.total.map(String.init) ?? "Needs all four" }

    /// True if the sheet is done.
    public func save() -> Bool {
        guard canSave else { return false }
        // A report that worked one of these out from the others can't say so any more.
        let isRescored = result.sections != original?.sections ?? [:]
        guard let others = isRescored ? try? reports.changes(rescoring: exam.id) : [], scores.save(result, with: others) else { problem = .save; return false }
        if isRescored { reports.rescored(saved: exam.id) }
        isFinished = true
        return true
    }
    /// An imported report goes too, since its exam may be nowhere else.
    public var hasReport: Bool { reports.report(exam.id) != nil }
    public func delete() -> Bool {
        guard let others = try? reports.changes(removing: exam.id), scores.delete(exam.id, with: others) else { problem = .delete; return false }
        reports.removed(exam.id)
        isFinished = true
        return true
    }
    /// Also true if there was nothing to discard.
    public func discard() -> Bool {
        // Otherwise what was kept would come back the next time.
        guard scores.keep(nil, for: exam.id) else { problem = .discard; return false }
        isFinished = true
        return true
    }
}

// MARK: Wording

extension ExamScores {
    /// How a section's latest score compares with the one before it. Only the difference, without saying whether that is good.
    public func change(_ section: ExamSection) -> String? {
        let points = points(section)
        guard points.count > 1, let last = points.last else { return nil }
        let before = points[points.count - 2], difference = last.score - before.score
        return difference == 0 ? "Same as \(before.exam.name)" : "\(abs(difference)) \(difference > 0 ? "higher" : "lower") than \(before.exam.name)"
    }

    public var lowestText: String? {
        guard let lowest else { return nil }
        let names = lowest.sections.map(\.title).formatted(.list(type: .and)), hasAll = lowest.scored == ExamSection.allCases.count
        if lowest.isAll { return "On \(lowest.exam.name), \(hasAll ? "all four sections" : "the \(lowest.scored) sections you entered") were the same, at \(lowest.score)." }
        return "On \(lowest.exam.name), your lowest \(lowest.sections.count == 1 ? "section was" : "sections were") \(names), at \(lowest.score)."
            + (hasAll ? "" : " This compares only the \(lowest.scored) sections you entered.")
    }
}

extension ExamResult {
    /// "Chem/Phys 124 · CARS 126"
    public var sectionText: String { ExamSection.allCases.compactMap { section in sections[section].map { "\(section.title) \($0)" } }.joined(separator: " · ") }
    /// "Biology 20 of 28, Physics 9 of 15"
    public var subjectText: String? {
        let parts = ReportSubject.allCases.compactMap { subject in subjects[subject].map { "\(subject.title) \($0.right) of \($0.total)" } }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
    public var missingText: String? {
        let missing = ExamSection.allCases.filter { sections[$0] == nil }
        return missing.isEmpty ? nil : "No total without \(missing.map(\.title).formatted(.list(type: .and)))"
    }
}

// MARK: Today

/// Offers once, below Today's suggestion, to enter the latest exam's scores: from 5 PM on its day, until they are entered, she closes
/// it, or two weeks pass.
@MainActor @Observable
public final class ExamScorePrompt {
    public static let key = "today.examScoresDismissed"
    private static let evening = 17, days = 14
    private let study: StudyModel
    private let exams: ExamPlanModel
    /// The day each exam had when she closed it, as `yyyy-MM-dd`. An exam moved to another day asks again.
    private var dismissed: [String: String]
    /// As of `refresh`.
    private var isEvening = false

    public init(study: StudyModel, exams: ExamPlanModel) {
        (self.study, self.exams) = (study, exams)
        dismissed = study.load(Self.key) ?? [:]
        refresh()
    }

    /// The time of day passes without anything else changing.
    public func refresh() {
        let now = study.now()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: now.timeZoneID) ?? .current
        let isLate = calendar.component(.hour, from: now.instant) >= Self.evening
        if isEvening != isLate { isEvening = isLate }
    }

    /// While Today is open, so the offer comes at 5 PM without anything being tapped.
    public func watch(every interval: Duration = .seconds(60)) async {
        while !Task.isCancelled {
            refresh()
            try? await Task.sleep(for: interval)
        }
    }

    public var exam: PracticeExam? {
        guard let exam = exams.examToScore, exams.today <= exam.day.adding(days: Self.days), exam.day < exams.today || isEvening else { return nil }
        return dismissed[exam.id] == exam.day.description ? nil : exam
    }

    public func dismiss(_ exam: PracticeExam) {
        var updated = dismissed.filter { exams.exam($0.key) != nil }
        updated[exam.id] = exam.day.description
        if study.save(Self.key, updated) { dismissed = updated }
    }
}
