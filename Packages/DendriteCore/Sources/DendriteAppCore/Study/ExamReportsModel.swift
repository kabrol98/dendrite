import DendriteCore
import Foundation
import Observation

/// Imported score reports. They change no answer, label, card or goal. `ReportAreas` is all that is
/// drawn from them. No request to ChatGPT holds them, and `SharedProgress` has no
/// field for them.
@MainActor @Observable
public final class ExamReportsModel {
    private let study: StudyModel
    /// Erasing or restoring all data ends this model.
    @ObservationIgnored private let generation: Int
    public private(set) var reports = ExamReports()
    /// The reports are damaged or from a newer version, or nothing could be read just now. Nothing is saved over them.
    public private(set) var isUnreadable = false

    public init(study: StudyModel) {
        self.study = study
        generation = study.generation
        read()
    }

    private func read() {
        do { (reports, isUnreadable) = (try study.store.setting(ExamReports.key).map { try ExamReports($0) } ?? ExamReports(), false) } catch { isUnreadable = true }
    }
    /// A read can fail once and work the next time.
    public func refresh() { if isUnreadable, study.generation == generation { read() } }

    public func report(_ examID: String) -> ExamReport? { reports.report(of: examID) }

    private static func change(_ reports: ExamReports) throws -> SettingChange { (ExamReports.key, reports.reports.isEmpty ? nil : try reports.data()) }

    /// Saves a report and its exam's scores together, so both are there or neither is. Only what the report has replaces a score that was
    /// there. False if nothing changed.
    public func save(_ report: ExamReport, _ result: ExamResult, with scores: ExamScoresModel) -> Bool {
        guard study.generation == generation, !isUnreadable, !scores.isUnreadable, report.isValid || result.isValid else { return false }
        var updated = reports
        if report.isValid { updated.save(report) }
        var merged = scores.result(report.id) ?? ExamResult(exam: report.exam)
        merged.exam = report.exam
        merged.sections.merge(result.sections) { $1 }
        merged.subjects.merge(result.subjects) { $1 }
        do { try study.store.saveSettings([Self.change(updated)] + (merged.isValid ? scores.changes(saving: merged, from: result) : [])) } catch { return false }
        reports = updated
        if merged.isValid { scores.saved(merged, from: result) }
        return true
    }

    /// What to save together with section scores she changed by hand: the report no longer says that it worked one out from the others.
    public func changes(rescoring examID: String) throws -> [SettingChange] {
        guard let updated = rescored(examID) else { return [] }
        return [try Self.change(updated)]
    }
    public func rescored(saved examID: String) { if let updated = rescored(examID) { reports = updated } }
    private func rescored(_ examID: String) -> ExamReports? {
        guard !isUnreadable, var report = report(examID), report.workedOut != nil else { return nil }
        report.workedOut = nil
        var updated = reports
        updated.save(report)
        return updated
    }

    /// Only the report. Its scores stay.
    public func delete(_ examID: String) -> Bool {
        guard study.generation == generation, let changes = try? changes(removing: examID), (try? study.store.saveSettings(changes)) != nil else { return false }
        removed(examID)
        return true
    }
    /// What to save together with deleting an exam or its scores.
    public func changes(removing examID: String) throws -> [SettingChange] {
        guard !isUnreadable, report(examID) != nil else { return [] }
        var updated = reports
        updated.delete(examID)
        return [try Self.change(updated)]
    }
    public func removed(_ examID: String) { reports.delete(examID) }

    /// Copies an exam's new name or day.
    public func keepUp(with exams: [PracticeExam]) {
        guard study.generation == generation, !isUnreadable else { return }
        var updated = reports
        for exam in exams { updated.update(LoggedExam(id: exam.id, name: exam.name, day: exam.day)) }
        if updated != reports, let change = try? Self.change(updated), (try? study.store.saveSettings([change])) != nil { reports = updated }
    }

    public static func keptKey(_ number: Int) -> String { "\(ExamReports.key).kept.\(number)" }

    /// Sets aside reports that can't be read, in a place of their own, and starts without any. She has confirmed it. If they can be read
    /// after all, they stay.
    public func startOver() -> Bool {
        guard isUnreadable, study.generation == generation else { return false }
        read()
        guard isUnreadable else { return true }
        do {
            guard let data = try study.store.setting(ExamReports.key), let free = try (1...9).first(where: { try study.store.setting(Self.keptKey($0)) == nil }) else { return false }
            try study.store.saveSettings([(Self.keptKey(free), data), (ExamReports.key, nil)])
        } catch { return false }
        (reports, isUnreadable) = (ExamReports(), false)
        return true
    }
}

// MARK: Reading a file

public enum ReportFile {
    public enum Failure: Error, Equatable { case unavailable, pdf(ReportPDF.Failure) }

    /// Reads the file where it is. No copy of it is made, and nothing of it is logged.
    public nonisolated static func read(_ url: URL) throws(Failure) -> ReportReading {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        // Coordination downloads a file that is still in the cloud.
        var data: Data?, failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { url in
            guard let file = try? FileHandle(forReadingFrom: url) else { return }
            defer { try? file.close() }
            data = try? file.read(upToCount: ReportPDF.maximumBytes + 1)
        }
        guard let data, !data.isEmpty else { throw .unavailable }
        do { return try ReportPDF.read(data) } catch { throw .pdf(error) }
    }

    public static func message(for failure: Failure) -> String {
        let reason = switch failure {
        case .unavailable: "The file could not be opened. Check that it has downloaded, then try again."
        case .pdf(.notAPDF): "This isn’t a PDF, or the file is damaged."
        case .pdf(.locked): "This PDF is locked with a password, so it can’t be read."
        case .pdf(.noText): "This PDF has only pictures of pages, as from a scanner, so there is no text to read."
        case .pdf(.otherKind): "This doesn’t look like a score report that Dendrite can read."
        case .pdf(.tooLarge): "This file is too large to be a score report."
        }
        return reason + " You can type the numbers in instead. Nothing was saved."
    }
}

// MARK: Checking what was read

/// What is in the fields of the review page.
public struct ReportDraft: Equatable {
    public enum Field: Hashable, Sendable {
        case score(ExamSection), total, right(ReportPart), questions(ReportPart)
        case gained, lost, same, flaggedRight, flaggedOpen, flaggedWrong
    }
    public static let changes: [Field] = [.gained, .lost, .same], flagged: [Field] = [.flaggedRight, .flaggedOpen, .flaggedWrong]

    public var name = ""
    public var day: LocalDay?
    private var texts: [Field: String] = [:]

    public init() {}
    public init(_ reading: ReportReading) {
        (name, day) = (reading.name ?? "", reading.day)
        func set(_ field: Field, _ value: Int?) { texts[field] = value.map(String.init) }
        for (section, score) in reading.scores { set(.score(section), score) }
        set(.total, reading.total)
        for (part, row) in reading.rows { set(.right(part), row.right); set(.questions(part), row.total) }
        if let changes = reading.changes { set(.gained, changes.wrongToRight); set(.lost, changes.rightToWrong); set(.same, changes.wrongToWrong) }
        if let flagged = reading.flagged { set(.flaggedRight, flagged.right); set(.flaggedOpen, flagged.unanswered); set(.flaggedWrong, flagged.wrong) }
    }

    public subscript(field: Field) -> String {
        get { texts[field] ?? "" }
        set {
            let digits = newValue.compactMap(\.wholeNumberValue).filter { $0 < 10 }.prefix(3).map(String.init).joined()
            texts[field] = digits.isEmpty ? nil : digits
        }
    }
    public func number(_ field: Field) -> Int? { Int(self[field]) }

    public func count(_ part: ReportPart) -> ExamResult.Count? { ReportReading.Row(right: number(.right(part)), total: number(.questions(part))).count }
    public var scores: [ExamSection: Int] { Dictionary(uniqueKeysWithValues: ExamSection.allCases.compactMap { section in number(.score(section)).flatMap { ExamResult.scoreRange.contains($0) ? (section, $0) : nil } }) }
    public var total: Int? { number(.total).flatMap { ExamReport.totalRange.contains($0) ? $0 : nil } }
    public var counts: [ReportPart: ExamResult.Count] { Dictionary(uniqueKeysWithValues: ReportPart.all.compactMap { part in count(part).map { (part, $0) } }) }
    public var check: ReportCheck { ReportCheck(scores: scores, total: total, counts: counts) }

    // MARK: Problems

    public func problem(score section: ExamSection) -> String? {
        self[.score(section)].isEmpty || scores[section] != nil ? nil : "A section score is from \(ExamResult.scoreRange.lowerBound) to \(ExamResult.scoreRange.upperBound)."
    }
    public var totalProblem: String? { self[.total].isEmpty || total != nil ? nil : "A total is from \(ExamReport.totalRange.lowerBound) to \(ExamReport.totalRange.upperBound)." }
    /// A number of questions alone is fine: the number right isn't always in the file. It just isn't saved.
    public func problem(_ part: ReportPart) -> String? {
        guard let right = number(.right(part)), count(part) == nil else { return number(.questions(part)) == 0 ? "The number of questions has to be at least 1." : nil }
        guard let total = number(.questions(part)) else { return "Enter the number of questions too, or leave both empty." }
        return total == 0 ? "The number of questions has to be at least 1." : right > total ? "The number right can’t be more than the number of questions." : nil
    }
    public func problem(group: [Field]) -> String? { (1..<group.count).contains(group.count { !self[$0].isEmpty }) ? "Enter all three, or leave all of them empty." : nil }

    public var hasProblem: Bool {
        totalProblem != nil || ExamSection.allCases.contains { problem(score: $0) != nil } || ReportPart.all.contains { problem($0) != nil }
            || problem(group: Self.changes) != nil || problem(group: Self.flagged) != nil
    }

    public var answerChanges: ExamReport.Changes? {
        guard let gained = number(.gained), let lost = number(.lost), let same = number(.same) else { return nil }
        return .init(wrongToRight: gained, rightToWrong: lost, wrongToWrong: same)
    }
    public var flaggedQuestions: ExamReport.Flagged? {
        guard let right = number(.flaggedRight), let open = number(.flaggedOpen), let wrong = number(.flaggedWrong) else { return nil }
        return .init(right: right, unanswered: open, wrong: wrong)
    }
}

/// One report on its way in. Nothing is saved before `save`.
@MainActor @Observable
public final class ReportImport: Identifiable {
    public enum Target: Hashable { case exam(String), own }

    public let plan: ExamPlanModel
    /// `nil` when she types it in.
    public let reading: ReportReading?
    private let original: ReportDraft
    /// For an exam of its own.
    private let newID = UUID().uuidString
    public var draft: ReportDraft
    /// Her answer to whether it is an exam that is already there.
    public var choice: Target?
    public var saveFailed = false
    /// Save waits for her answer to `questions`.
    public var asks = false

    public init(_ plan: ExamPlanModel, _ reading: ReportReading? = nil) {
        (self.plan, self.reading) = (plan, reading)
        original = reading.map(ReportDraft.init) ?? ReportDraft()
        draft = original
    }

    public var hasEdits: Bool { draft != original || choice != nil }
    private var name: String { String(draft.name.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(ExamPlanModel.maximumName)) }

    // MARK: Which exam

    /// The same report from before. Saving replaces it.
    public var previous: ExamReport? {
        let reports = plan.reports.reports
        if let same = reports.same(as: .init(name: reading?.name, day: reading?.day)) { return same }
        guard let day = draft.day else { return nil }
        return reports.same(as: .init(name: name, day: day)) ?? reports.reports.last { $0.exam.day == day && ExamName($0.exam.name) == ExamName(name) }
    }

    /// Exams already taken that could be this one: on the same day, or clearly with the same name.
    public var candidates: [LoggedExam] {
        guard previous == nil else { return [] }
        var exams = plan.exams.map { LoggedExam(id: $0.id, name: $0.name, day: $0.day) }
        for exam in plan.scores.scores.results.map(\.exam) + plan.reports.reports.reports.map(\.exam) where !exams.contains(where: { $0.id == exam.id }) { exams.append(exam) }
        return exams.filter { $0.day <= plan.today && ($0.day == draft.day || ExamName($0.name) == ExamName(name)) }
    }

    /// `nil` while she has to choose.
    private var target: LoggedExam? {
        guard let day = draft.day else { return nil }
        // Her plan decides what its exams are called.
        if let previous { return plan.exam(previous.id) == nil && !name.isEmpty ? LoggedExam(id: previous.id, name: name, day: day) : previous.exam }
        let candidates = candidates
        switch candidates.isEmpty ? .own : choice {
        case .exam(let id): return candidates.first { $0.id == id }
        case .own: return LoggedExam(id: newID, name: name, day: day)
        case nil: return nil
        }
    }
    public var needsChoice: Bool { !candidates.isEmpty && target == nil }
    /// What saving writes over, for an exam that is already there.
    public var replaceNote: String? {
        guard let target else { return nil }
        if previous != nil { return "You imported this report before. Saving replaces it under \(target.name), \(target.day.withWeekday)." }
        if plan.reports.report(target.id) != nil { return "\(target.name) already has a report. Saving replaces it." }
        if plan.scores.result(target.id) == nil { return plan.scores.draft(target.id) == nil ? nil : "You started entering scores for \(target.name). Anything empty here stays as you typed it." }
        return "You already entered scores for \(target.name). Saving replaces them with these. Anything empty here stays as you entered it."
    }

    // MARK: What to check

    public var dayProblem: String? {
        guard let day = draft.day else { return "The day wasn’t found. Choose the day you took it." }
        return day > plan.today ? "This day is still ahead. Choose the day you took it." : nil
    }
    private func field(_ part: ReportReading.Field) -> [ReportDraft.Field] {
        switch part { case .day: []; case .total: [.total]; case .score(let section): [.score(section)]; case .row(let part): [.right(part), .questions(part)] }
    }
    /// Until she changes it, or for as long as it doesn't add up.
    public func isUncertain(_ part: ReportReading.Field, _ check: ReportCheck) -> Bool {
        if check.doubtful.contains(part) { return true }
        if case .row(.section(let section)) = part, passageProblem(section) != nil { return true }
        guard reading?.uncertain.contains(part) == true else { return false }
        return part == .day ? draft.day == original.day : field(part).allSatisfy { draft[$0] == original[$0] }
    }
    public func isWorkedOut(_ section: ExamSection) -> Bool { reading?.workedOut == section && draft.total == original.total && draft.scores == original.scores }

    /// The passages of a section are in the file, but have no fields.
    public func passageProblem(_ section: ExamSection) -> String? {
        guard let sum = reading?.passageSums[section], let count = draft.count(.section(section)), count != sum else { return nil }
        return "\(section.title) is \(count.text) as a section, but its passages add up to \(sum.text)."
    }

    // MARK: Asking before it is saved

    /// Numbers that contradict each other.
    public var contradictions: [String] { draft.check.problems.map(\.summary) + ExamSection.allCases.compactMap(passageProblem) }
    /// What she typed for this exam under its scores, never saved, and would lose to other numbers from the report.
    public var replacements: [String] {
        guard let result, let typed = plan.scores.draft(result.id) else { return [] }
        let saved = plan.scores.result(result.id).map(ScoreDraft.init) ?? ScoreDraft(), new = ScoreDraft(result)
        func differs(_ mine: String, _ old: String, _ new: String) -> Bool { !mine.isEmpty && mine != old && mine != new }
        return result.sections.keys.sorted { ExamSection.allCases.firstIndex(of: $0)! < ExamSection.allCases.firstIndex(of: $1)! }.filter { differs(typed[$0], saved[$0], new[$0]) }
            .map { "You typed \(typed[$0]) for \($0.title) and didn’t save it. The report has \(new[$0])." }
            + ReportSubject.allCases.filter { subject in
                result.subjects[subject] != nil && (differs(typed[right: subject], saved[right: subject], new[right: subject]) || differs(typed[total: subject], saved[total: subject], new[total: subject]))
            }.map { subject in
                func text(_ draft: ScoreDraft) -> String { "\(draft[right: subject].isEmpty ? "–" : draft[right: subject]) of \(draft[total: subject].isEmpty ? "–" : draft[total: subject])" }
                return "You typed \(text(typed)) for \(subject.title) and didn’t save it. The report has \(text(new))."
            }
    }
    public var questions: [String] { contradictions + replacements }
    public var questionTitle: String { contradictions.isEmpty ? "Replace what you typed?" : "Some numbers don’t add up" }


    private var result: ExamResult? {
        target.map { exam in
            let counts = draft.counts
            return ExamResult(exam: exam, sections: draft.scores, subjects: Dictionary(uniqueKeysWithValues: ReportSubject.allCases.compactMap { subject in counts[.subject(subject)].map { (subject, $0) } }))
        }
    }
    private var report: ExamReport? {
        target.map { exam in
            // The separate subjects are kept with the scores, so that they are in one place only.
            let counts = draft.counts.filter { if case .subject = $0.key { false } else { true } }
            return ExamReport(
                exam: exam, printed: .init(name: reading?.name ?? previous?.printed.name, day: reading?.day ?? previous?.printed.day),
                imported: previous?.imported ?? plan.today, total: draft.total,
                workedOut: reading?.workedOut.flatMap { isWorkedOut($0) ? $0 : nil }, counts: counts, changes: draft.answerChanges, flagged: draft.flaggedQuestions)
        }
    }

    public var canSave: Bool {
        guard !draft.hasProblem, dayProblem == nil, previous != nil || !name.isEmpty, let report, let result else { return false }
        return report.isValid || result.isValid
    }

    /// True if the page is done. Otherwise it may ask first.
    /// - Parameter isConfirmed: she has seen `questions` and saves anyway.
    public func save(isConfirmed: Bool = false) -> Bool {
        guard canSave, let report, let result else { return false }
        guard isConfirmed || questions.isEmpty else { asks = true; return false }
        saveFailed = !plan.reports.save(report, result, with: plan.scores)
        return !saveFailed
    }
}

// MARK: Wording

public extension ReportPart {
    var title: String {
        switch self {
        case .section(let section): section.title
        case .subject(let subject): subject.title
        case .psychSoc: "Psychology and sociology"
        case .carsSubject: "CARS"
        case .area(let number): "\(number). \(Self.areaName(number))"
        case .skill(let skill):
            switch skill {
            case .science1: "Science 1: knowing the principles"
            case .science2: "Science 2: reasoning and problem-solving"
            case .science3: "Science 3: research design"
            case .science4: "Science 4: data and statistics"
            case .cars1: "CARS 1: comprehension"
            case .cars2: "CARS 2: reasoning within the text"
            case .cars3: "CARS 3: reasoning beyond the text"
            }
        case .difficulty(let difficulty): difficulty.rawValue.capitalized
        case .passage(let passage):
            switch passage {
            case .discrete: "Discrete, without a passage"
            case .pseudoDiscrete: "Beside a passage, but not about it"
            case .passageOnly: "Needs only the passage"
            case .both: "Needs the passage and outside knowledge"
            }
        }
    }

    /// The rows of a report in groups, in the order they are shown.
    static let groups: [(title: String, parts: [ReportPart])] = [
        ("By section", ExamSection.allCases.map(ReportPart.section)),
        ("By foundational concept", areas.map(ReportPart.area)),
        ("By subject", subjects),
        ("By skill", Skill.allCases.map(ReportPart.skill)),
        ("By difficulty", Difficulty.allCases.map(ReportPart.difficulty)),
        ("By what the passage is needed for", Passage.allCases.map(ReportPart.passage)),
    ]
}

public extension ExamResult.Count {
    var text: String { "\(right) of \(total)" }
    var percent: String { "\(Int((Double(right) / Double(total) * 100).rounded()))%" }
}

public extension ReportCheck.Problem {
    var text: String { summary + " Check them against your report." }
    var summary: String {
        func sentence(_ parts: String, _ sum: ExamResult.Count, _ whole: String, _ total: ExamResult.Count) -> String { "\(parts) add up to \(sum.text), but \(whole) \(total.text)." }
        return switch self {
        case .total(let sections, let total): "The sections add up to \(sections), but the total is \(total)."
        case .rest(let section, let score): "The total and the other three would leave \(score) for \(section.title), which isn’t a possible score."
        case .areas(let sum, let whole): sentence("The foundational concepts", sum, "the three science sections have", whole)
        case .scienceSkills(let sum, let whole): sentence("The science skills", sum, "the three science sections have", whole)
        case .carsSkills(let sum, let whole): sentence("The CARS skills", sum, "the CARS section has", whole)
        case .cars(let subject, let whole): "CARS is \(subject.text) by subject, but \(whole.text) as a section."
        case .difficulty(let sum, let whole): sentence("The levels of difficulty", sum, "the four sections have", whole)
        case .passages(let sum, let whole): sentence("The rows by passage", sum, "the four sections have", whole)
        }
    }
    /// The group of rows it is shown under. `nil` for the scores.
    var group: String? {
        switch self {
        case .total, .rest: nil
        case .areas: "By foundational concept"
        case .scienceSkills, .carsSkills: "By skill"
        case .cars: "By subject"
        case .difficulty: "By difficulty"
        case .passages: "By what the passage is needed for"
        }
    }
}

public extension ExamReport {
    /// The total to show beside the exam's scores as they are now, and a note if the file had another.
    func total(with result: ExamResult?) -> (score: Int?, note: String?) {
        guard let sum = result?.total else { return (total, nil) }
        return (sum, total.flatMap { $0 == sum ? nil : "The section scores add up to this. The total on the report is \($0)." })
    }
}

public extension ExamReports {
    /// "Was 6 of 30 (20%) on Trial 1". Only the numbers, without saying whether that is good.
    func moveText(_ area: Int, on examID: String) -> String? { move(area, on: examID).map { "Was \($0.before.text) (\($0.before.percent)) on \($0.exam.name), \($0.exam.day.short)" } }
}
