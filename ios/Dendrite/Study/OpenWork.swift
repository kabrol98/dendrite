import DendriteCore
import Foundation
import Observation

/// Something she started and hasn't finished.
enum OpenWork: Hashable {
    /// A study session or a review of missed questions.
    case session(topicID: String)
    /// Recall on one topic.
    case recall(topicID: String)
    case review
    case passage(id: String)
    /// By its ID.
    case guidedLesson(String)
    case gap(topicID: String)
    case lesson(Lesson)

    var isSession: Bool { if case .session = self { true } else { false } }

    /// Saved, so never change one.
    var key: String {
        switch self {
        case .session: "session"
        case .recall: "recall"
        case .review: "review"
        case .passage: "passage"
        case .guidedLesson(let id): "guided." + id
        case .gap: "gap"
        case .lesson(let lesson): "lesson." + lesson.rawValue
        }
    }

    /// Where it is done.
    static func key(_ screen: Navigation.Screen?) -> String? {
        switch screen {
        case .practice: "session"
        case .session: "recall"
        case .review: "review"
        case .passage: "passage"
        case .guidedLesson(let id): "guided." + id
        case .gap: "gap"
        case .lesson(let lesson): "lesson." + lesson.rawValue
        default: nil
        }
    }
}

/// What she left unfinished, so that Today can offer it first. Timed sections are not here, since an open one fills the screen.
@MainActor @Observable
final class OpenWorkModel {
    static let key = "today.opened"
    private let study: StudyModel
    private let generation: Int
    private let sessions: PracticeModel
    private let passages: PassageModel
    private let guided: GuidedLessonShelf
    private let lessons: [TutorModel]
    private let gaps: GapModel
    private let review: RecallSession
    private let recall: RecallSession
    /// Which screens were opened, the latest first. Whether their work is still open is asked each time.
    private var opened: [Opened]

    private struct Opened: Codable {
        let key: String
        /// `yyyy-MM-dd`
        let day: String
    }

    init(study: StudyModel, sessions: PracticeModel, passages: PassageModel, guided: GuidedLessonShelf, lessons: [TutorModel], gaps: GapModel, review: RecallSession, recall: RecallSession) {
        (self.study, self.sessions, self.passages, self.guided, self.lessons, self.gaps, self.review, self.recall) = (study, sessions, passages, guided, lessons, gaps, review, recall)
        generation = study.generation
        opened = study.load(Self.key) ?? []
    }

    /// If it can't be saved, only the order is off next time, so nothing is reported.
    func opened(_ screen: Navigation.Screen?) {
        let day = study.now().localDay.description
        guard let key = OpenWork.key(screen), opened.first?.key != key || opened.first?.day != day, study.generation == generation else { return }
        opened = Array(([Opened(key: key, day: day)] + opened.filter { $0.key != key }).prefix(20))
        if let data = try? JSONEncoder().encode(opened) { try? study.store.saveSetting(Self.key, data) }
    }

    /// The one she opened last comes first. Work left by a version that didn't note this comes after that, in the order below.
    var all: [OpenWork] {
        var open: [OpenWork] = []
        if let session = sessions.session, session.ended == nil { open.append(.session(topicID: session.topicID)) }
        if recall.isPaused, let id = recall.round.topicID { open.append(.recall(topicID: id)) }
        if review.isPaused, review.hasAnswers { open.append(.review) }
        if let passage = passages.openPassage { open.append(.passage(id: passage.id)) }
        if let gap = gaps.open { open.append(.gap(topicID: gap.topicID)) }
        open += guided.open.map { .guidedLesson($0.id) }
        open += lessons.filter { $0.progress.hasStarted && !$0.isAtEnd }.map { .lesson($0.lesson) }
        let places = Dictionary(uniqueKeysWithValues: opened.enumerated().map { ($0.element.key, $0.offset) })
        return open.enumerated().sorted { a, b in (places[a.element.key] ?? .max, a.offset) < (places[b.element.key] ?? .max, b.offset) }.map(\.element)
    }

    /// What she last opened today or yesterday, the latest first. Only this goes ahead of everything else on Today.
    var recent: [OpenWork] {
        let today = study.now().localDay
        let keys = Set(opened.filter { LocalDay($0.day).map { today.days(since: $0) <= 1 } == true }.map(\.key))
        return all.filter { keys.contains($0.key) }
    }

    /// For "Jump back in": the rest. No study session can start before the open one is finished, so that one comes first and is never
    /// left out. The daily review has its own card, and work on a gap is in Your week.
    func waiting(besides step: TodayStep) -> [OpenWork] {
        let rest = all.filter { work in
            switch work { case .review, .gap: false; default: TodayStep.continuing(work) != step }
        }
        return Array((rest.filter(\.isSession) + rest.filter { !$0.isSession }).prefix(3))
    }
}
