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
struct MistakeDraft: Equatable {
    var section: ExamSection? { didSet { if section?.hasTopics == false { topicID = nil } } }
    var topicID: String?
    var reason: MistakeReason?
    var note = ""

    init() {}
    init(_ mistake: ExamMistake) { (section, topicID, reason, note) = (mistake.section, mistake.topicID, mistake.reason, mistake.note) }

    var isReady: Bool { section != nil && reason != nil && (section?.hasTopics == false || topicID != nil) }
    /// More than a section, which is only carried over from the last question.
    var hasContent: Bool { topicID != nil || reason != nil || !note.isEmpty }
}

/// The questions missed on practice exams. Every change is saved at once.
@MainActor @Observable
final class MistakeLogModel {
    static let maximumNote = 200

    struct TopicGroup: Identifiable {
        let id: String
        let name: String
        let topics: [Syllabus.Entry]
    }

    private let study: StudyModel
    /// Erasing or restoring all data ends this model.
    @ObservationIgnored private let generation: Int
    private(set) var log = MistakeLog()
    /// Read once, when a screen first needs a topic.
    @ObservationIgnored private lazy var syllabus = study.starter?.syllabus ?? CardLibrary.bundledSyllabus()
    @ObservationIgnored private lazy var topics = Dictionary(uniqueKeysWithValues: (syllabus?.topics ?? []).map { ($0.id, $0) })
    @ObservationIgnored private lazy var categories = Dictionary(uniqueKeysWithValues: (syllabus?.categories ?? []).map { ($0.id, $0) })

    init(study: StudyModel) {
        self.study = study
        generation = study.generation
        log = (try? study.store.mistakeLog()) ?? MistakeLog()
    }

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
        guard draft.isReady, let section = draft.section, let reason = draft.reason else { return false }
        let note = draft.note.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let mistake = ExamMistake(
            id: old?.id ?? UUID().uuidString, examID: examID, section: section, topicID: draft.topicID, reason: reason,
            note: String(note.prefix(Self.maximumNote)), logged: old?.logged ?? study.now())
        let exam = exam.map(Self.logged)
        return write { try study.store.saveMistake(mistake, on: exam) } then: { $0.save(mistake, on: exam) }
    }

    @discardableResult
    func delete(_ mistake: ExamMistake) -> Bool { write { try study.store.deleteMistake(mistake.id) } then: { $0.delete(mistake.id) } }
    @discardableResult
    func deleteLog(of examID: String) -> Bool { write { try study.store.deleteMistakes(in: examID) } then: { $0.deleteAll(in: examID) } }

    /// Copies a new name or day to the exam's log, so it stays right if the exam is deleted. A failure is not worth an alert:
    /// the calendar still has the right name, and this is tried again each time the plan is refreshed.
    func keepUp(with exams: [PracticeExam]) {
        guard study.generation == generation, !log.exams.isEmpty else { return }
        for exam in exams.map(Self.logged) where log.exams.contains(where: { $0.id == exam.id && $0 != exam }) {
            if (try? study.store.updateLoggedExam(exam)) != nil { log.update(exam) }
        }
    }

    private static func logged(_ exam: PracticeExam) -> LoggedExam { LoggedExam(id: exam.id, name: exam.name, day: exam.day) }

    /// Changes what is shown only after the store has it. Data that was erased or replaced is never written to.
    private func write(_ change: () throws -> Void, then update: (inout MistakeLog) -> Void) -> Bool {
        guard study.generation == generation else { return false }
        do { try change() } catch {
            study.saveFailed = true
            return false
        }
        update(&log)
        return true
    }
}

extension ExamPlanModel {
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
