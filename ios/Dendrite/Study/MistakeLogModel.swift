import DendriteCore
import Foundation
import Observation

extension ExamSection {
    var title: String {
        switch self {
        case .chemPhys: "Chem/Phys"
        case .cars: "CARS"
        case .bioBiochem: "Bio/Biochem"
        case .psychSoc: "Psych/Soc"
        }
    }
}

extension MistakeReason {
    var title: String {
        switch self {
        case .didNotKnow: "Didn’t know it"
        case .misread: "Misread it"
        case .reasoningSlip: "Reasoning slip"
        case .ranOutOfTime: "Ran out of time"
        }
    }
}

/// A missed question being logged or changed.
struct MistakeDraft: Codable, Equatable {
    static let maximumNote = 1000

    var section: ExamSection? { didSet { if section?.hasTopics == false { topicID = nil } } }
    var topicID: String?
    var reason: MistakeReason?
    var note = ""

    init() {}
    /// A choice this version does not know is left open, and the rest is kept.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        section = try? values.decode(ExamSection.self, forKey: .section)
        topicID = try? values.decode(String.self, forKey: .topicID)
        reason = try? values.decode(MistakeReason.self, forKey: .reason)
        note = (try? values.decode(String.self, forKey: .note)) ?? ""
    }
    init(_ mistake: ExamMistake) { (section, topicID, reason, note) = (mistake.section, mistake.topicID, mistake.reason, mistake.note) }

    var isTooLong: Bool { note.count > Self.maximumNote }
    var isReady: Bool { !isTooLong && section != nil && reason != nil && (section?.hasTopics == false || topicID != nil) }
    /// More than a section, which is only carried over from the last question.
    var hasContent: Bool { topicID != nil || reason != nil || !note.isEmpty }
}

/// The questions missed on practice exams. Every change is saved at once. A failed save returns `false` for the open sheet
/// to show, since the app's own alert would close the sheet and what was typed with it.
@MainActor @Observable
final class MistakeLogModel {
    static let draftsKey = "mistake.drafts"

    struct TopicGroup: Identifiable {
        let id: String
        let name: String
        let topics: [Syllabus.Entry]
    }

    private let study: StudyModel
    /// Erasing or restoring all data ends this model.
    @ObservationIgnored private let generation: Int
    private(set) var log = MistakeLog()
    /// The log or the drafts could not be read. Nothing is added, changed or deleted until both can be.
    private(set) var isUnreadable = false
    /// Unfinished entries by mistake ID, or by exam for a new one. A setting like the tutor's drafts, so backups hold them too.
    private var drafts: [String: MistakeDraft] = [:]
    /// The drafts as saved. Only the ones that change are written over, so what this version cannot read stays.
    @ObservationIgnored private var savedDrafts: [String: Any] = [:]
    /// Read once, when a screen first needs a topic.
    @ObservationIgnored private lazy var syllabus = study.starter?.syllabus ?? CardLibrary.bundledSyllabus()
    @ObservationIgnored private lazy var topics = Dictionary(uniqueKeysWithValues: (syllabus?.topics ?? []).map { ($0.id, $0) })
    @ObservationIgnored private lazy var categories = Dictionary(uniqueKeysWithValues: (syllabus?.categories ?? []).map { ($0.id, $0) })

    init(study: StudyModel) {
        self.study = study
        generation = study.generation
        read()
    }

    private func read() {
        do {
            let (log, setting) = (try study.store.mistakeLog(), try study.store.setting(Self.draftsKey))
            // Every version writes an object here. Anything else is damage with nothing to recover.
            savedDrafts = setting.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            drafts = savedDrafts.compactMapValues { value in
                guard let value = value as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
                return try? JSONDecoder().decode(MistakeDraft.self, from: data)
            }
            (self.log, isUnreadable) = (log, false)
        } catch { isUnreadable = true }
    }

    /// Tries again to read what could not be read.
    func refresh() { if isUnreadable, study.generation == generation { read() } }

    // MARK: What the screens show

    func count(_ examID: String) -> Int { log.mistakes.count { $0.examID == examID } }
    /// "3 mistakes logged", or `nil` for none.
    func countText(_ examID: String) -> String? {
        let count = count(examID)
        return count == 0 ? nil : "\(count) mistake\(count == 1 ? "" : "s") logged"
    }
    /// The last one logged comes first.
    func entries(_ examID: String) -> [ExamMistake] { log.mistakes(in: examID).reversed() }

    func topicName(_ id: String) -> String { topics[id]?.name ?? "A topic no longer listed" }
    /// Where a topic sits: its broader topic, or else its category.
    func place(of topic: Syllabus.Entry) -> String { topic.parentID.flatMap { topics[$0]?.name } ?? categories[topic.categoryID]?.name ?? "" }
    func title(of mistake: ExamMistake) -> String { mistake.topicID.map(topicName) ?? mistake.section.title }

    // MARK: Finding a topic

    /// Every topic a section can ask about, under each of its categories that list it. Topics already logged for the exam come first.
    func groups(in section: ExamSection, examID: String) -> [TopicGroup] {
        let logged = log.summary(of: examID).topics.compactMap { topics[$0.value] }.filter { isTopic($0, in: section) }
        let all = (syllabus?.categories ?? []).filter { $0.section == section.rawValue }.map { category in
            TopicGroup(id: category.id, name: category.name, topics: syllabus!.topics.filter { $0.categoryID == category.id || $0.alsoIn.contains(category.id) })
        }
        return (logged.isEmpty ? [] : [TopicGroup(id: "logged", name: "Already logged for this exam", topics: logged)]) + all
    }

    /// Topics holding every word, in any order. The section's own come first, since an exam section can also draw on another's topics.
    func search(_ text: String, in section: ExamSection) -> [TopicGroup] {
        let words = Self.plain(text).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty, let syllabus else { return [] }
        func holds(_ text: String) -> Bool { let text = Self.plain(text); return words.allSatisfy { text.contains($0) } }
        let named = syllabus.topics.filter { holds($0.name) }
        let known = Set(named.map(\.id))
        let near = syllabus.topics.filter { !known.contains($0.id) && holds("\($0.name) \(place(of: $0)) \(categories[$0.categoryID]?.name ?? "")") }
        let found = named + near
        return [
            TopicGroup(id: "here", name: section.title, topics: found.filter { isTopic($0, in: section) }),
            TopicGroup(id: "elsewhere", name: "Other sections", topics: found.filter { !isTopic($0, in: section) }),
        ].filter { !$0.topics.isEmpty }
    }

    private func isTopic(_ topic: Syllabus.Entry, in section: ExamSection) -> Bool {
        ([topic.categoryID] + topic.alsoIn).contains { categories[$0]?.section == section.rawValue }
    }
    private static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    // MARK: Editing

    /// Logs a new mistake, or changes one. `exam` is `nil` once the exam has left the calendar.
    @discardableResult
    func save(_ draft: MistakeDraft, to examID: String, on exam: PracticeExam?, changing old: ExamMistake? = nil) -> Bool {
        guard draft.isReady, !isUnreadable, let section = draft.section, let reason = draft.reason else { return false }
        let note = draft.note.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let mistake = ExamMistake(
            id: old?.id ?? UUID().uuidString, examID: examID, section: section, topicID: draft.topicID, reason: reason,
            note: note, logged: old?.logged ?? study.now())
        let exam = exam.map(Self.logged)
        return write(clearing: [Self.key(examID, old)]) { try study.store.saveMistake(mistake, on: exam, with: $0) } then: { $0.save(mistake, on: exam) }
    }

    @discardableResult
    func delete(_ mistake: ExamMistake) -> Bool {
        write(clearing: [mistake.id]) { try study.store.deleteMistake(mistake.id, with: $0) } then: { $0.delete(mistake.id) }
    }
    @discardableResult
    func deleteLog(of examID: String) -> Bool {
        write(clearing: log.mistakes(in: examID).map(\.id) + [Self.key(examID, nil)]) {
            try study.store.deleteMistakes(in: examID, with: $0)
        } then: { $0.deleteAll(in: examID) }
    }

    // MARK: Drafts

    private static let newPrefix = "new."
    private static func key(_ examID: String, _ mistake: ExamMistake?) -> String { mistake?.id ?? newPrefix + examID }

    func draft(for examID: String, changing mistake: ExamMistake? = nil) -> MistakeDraft? { drafts[Self.key(examID, mistake)] }
    /// A new question was started for some exam.
    var hasNewDraft: Bool { drafts.keys.contains { $0.hasPrefix(Self.newPrefix) } }

    /// Keeps an unfinished entry through a closed app. `nil` clears it.
    @discardableResult
    func keep(_ draft: MistakeDraft?, for examID: String, changing mistake: ExamMistake? = nil) -> Bool {
        let key = Self.key(examID, mistake)
        guard study.generation == generation, !isUnreadable else { return false }
        guard draft != drafts[key] else { return true }
        var updated = savedDrafts
        do {
            updated[key] = try draft.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
            try study.store.saveSetting(Self.draftsKey, Self.data(updated))
        } catch { return false }
        (savedDrafts, drafts[key]) = (updated, draft)
        return true
    }

    private static func data(_ drafts: [String: Any]) throws -> Data? { drafts.isEmpty ? nil : try JSONSerialization.data(withJSONObject: drafts) }

    /// What a new question was started for is gone with its exam. Tried again each time, like the names below.
    private func clearNewDrafts(except exams: [PracticeExam]) {
        let kept = Set(exams.map { Self.key($0.id, nil) })
        let updated = savedDrafts.filter { !$0.key.hasPrefix(Self.newPrefix) || kept.contains($0.key) }
        guard !isUnreadable, updated.count != savedDrafts.count, (try? study.store.saveSetting(Self.draftsKey, Self.data(updated))) != nil else { return }
        (savedDrafts, drafts) = (updated, drafts.filter { updated[$0.key] != nil })
    }

    /// Clears new questions started for exams that are gone, and copies a new name or day to the exam's log, so it stays right
    /// if the exam is deleted. A failure is not worth an alert: this is tried again each time the plan is refreshed.
    func keepUp(with exams: [PracticeExam]) {
        guard study.generation == generation else { return }
        clearNewDrafts(except: exams)
        for exam in exams.map(Self.logged) where log.exams.contains(where: { $0.id == exam.id && $0 != exam }) {
            if (try? study.store.updateLoggedExam(exam)) != nil { log.update(exam) }
        }
    }

    private static func logged(_ exam: PracticeExam) -> LoggedExam { LoggedExam(id: exam.id, name: exam.name, day: exam.day) }

    /// Changes what is shown only after the store has it. Data that was erased or replaced is never written to.
    /// The drafts it settles are cleared in the same transaction.
    private func write(clearing keys: [String], _ change: (SettingChange?) throws -> Void, then update: (inout MistakeLog) -> Void) -> Bool {
        guard study.generation == generation, !isUnreadable else { return false }
        let updated = savedDrafts.filter { !keys.contains($0.key) }
        do { try change(updated.count == savedDrafts.count ? nil : (Self.draftsKey, Self.data(updated))) } catch { return false }
        (savedDrafts, drafts) = (updated, drafts.filter { updated[$0.key] != nil })
        update(&log)
        return true
    }
}

/// One open entry: a new question, or a change to a logged one. What is typed is kept until it is saved or discarded.
@MainActor @Observable
final class MistakeEditor: Identifiable {
    let mistakes: MistakeLogModel
    let examID: String
    let exam: PracticeExam?
    let original: ExamMistake?
    var draft: MistakeDraft { didSet { if draft != oldValue, !isFinished { isKept = mistakes.keep(hasUnsaved ? draft : nil, for: examID, changing: original) } } }
    /// False while an unfinished entry could not be kept, so closing the app would lose it.
    private(set) var isKept = true
    /// Set when saving or deleting failed. The draft is still there.
    var problem: Problem?
    /// The last question logged here, and how many so far.
    private(set) var last: String?
    private(set) var savedCount = 0
    /// A keyboard can still correct a word while the sheet closes. That must not bring the draft back.
    @ObservationIgnored private var isFinished = false

    enum Problem {
        case save, delete
        var title: String { self == .save ? "That could not be saved" : "That could not be deleted" }
        var message: String {
            (self == .save ? "What you entered is still here. " : "Nothing changed. ") + "Check that the iPad has free storage, then try again."
        }
    }

    init(_ mistakes: MistakeLogModel, examID: String, exam: PracticeExam?, changing original: ExamMistake? = nil) {
        (self.mistakes, self.examID, self.exam, self.original) = (mistakes, examID, exam, original)
        draft = mistakes.draft(for: examID, changing: original) ?? original.map(MistakeDraft.init) ?? MistakeDraft()
    }

    var hasUnsaved: Bool { original.map { MistakeDraft($0) != draft } ?? draft.hasContent }
    var canSave: Bool { draft.isReady && hasUnsaved }

    /// Shown once a note gets close to its limit.
    var noteCount: String? {
        let (count, limit) = (draft.note.count, MistakeDraft.maximumNote)
        if draft.isTooLong { return "That’s \(count.formatted()) characters. Shorten it to \(limit.formatted()) to save it." }
        return count >= limit - 100 ? "\(count.formatted()) of \(limit.formatted()) characters" : nil
    }

    /// True if the sheet is done. After a new question it stays open for the next one, and keeps the section, since missed
    /// questions are usually gone through in order.
    func save() -> Bool {
        guard canSave else { return false }
        guard mistakes.save(draft, to: examID, on: exam, changing: original) else {
            problem = .save
            return false
        }
        if original != nil {
            isFinished = true
            return true
        }
        if let saved = mistakes.log.mistakes.last { last = "\(mistakes.title(of: saved)) · \(saved.reason.title)" }
        savedCount += 1
        var next = MistakeDraft()
        next.section = draft.section
        draft = next
        return false
    }

    /// True if the entry is gone.
    func delete() -> Bool {
        guard let original else { return false }
        guard mistakes.delete(original) else {
            problem = .delete
            return false
        }
        isFinished = true
        return true
    }

    func discard() {
        isFinished = true
        mistakes.keep(nil, for: examID, changing: original)
    }
}

extension ExamPlanModel {
    /// While the plan cannot be read, its exams only look removed. Nothing should be deleted because of that.
    var canDeleteMistakes: Bool { !isUnreadable && !mistakes.isUnreadable }

    /// From the exam's own day, since the student may go through it that evening.
    func canLogMistakes(_ exam: PracticeExam) -> Bool { exam.day <= today }

    struct RemovedExam: Identifiable, Equatable {
        let id: String
        let name: String
        let day: LocalDay?
    }

    /// Logs whose exam is not in the calendar: it was deleted, or the plan could not be read. Latest first.
    var removedExams: [RemovedExam] {
        let current = Set(plan.exams.map(\.id))
        var seen: Set<String> = []
        return mistakes.log.mistakes.map(\.examID).filter { !current.contains($0) && seen.insert($0).inserted }.map { id in
            let exam = mistakes.log.exams.first { $0.id == id }
            return RemovedExam(id: id, name: exam?.name ?? "Practice exam", day: exam?.day)
        }
        .sorted { ($0.day?.description ?? "") > ($1.day?.description ?? "") }
    }
}
