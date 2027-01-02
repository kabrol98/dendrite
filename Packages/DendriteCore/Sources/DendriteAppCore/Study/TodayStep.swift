import DendriteCore
import Foundation
import Observation

/// The one thing Today suggests. The order is written down in docs/learning.md.
public enum TodayStep: Equatable {
    /// Its clock is running, and nothing else can start.
    case timedSection
    /// Recall on a topic, a passage, a guided lesson or work on a gap. The other kinds have a step of their own.
    case open(OpenWork)
    /// A session is open, and only one can be.
    case resumeSession(topicID: String)
    case logExam(PracticeExam)
    case reviewDue(Int)
    case lesson(Lesson, hasStarted: Bool)
    /// Today's review has something due.
    case review
    case practice(topicID: String)
    case chooseTopic
    /// Recall, to pick a topic.
    case recall

    public static func continuing(_ work: OpenWork) -> TodayStep {
        switch work {
        case .session(let topicID): .resumeSession(topicID: topicID)
        case .review: .review
        case .lesson(let lesson): .lesson(lesson, hasStarted: true)
        case .recall, .passage, .guidedLesson, .gap: .open(work)
        }
    }

    /// The first lesson is the one to start with, and the one whose next step counts once it is finished.
    /// - Parameter open: what she left unfinished and opened today or yesterday, the latest first. It goes ahead of everything, except around a practice exam.
    @MainActor public static func next(lessons: [TutorModel], sessions: PracticeModel, plan: RecallPlan, examLog: ExamLogPrompt, open: [OpenWork] = []) -> TodayStep {
        if sessions.isInTimedSection { return .timedSection }
        if let latest = open.first, !examLog.isExamDayOrDayAfter { return .continuing(latest) }
        if let open = sessions.session, open.ended == nil { return .resumeSession(topicID: open.topicID) }
        if let exam = examLog.exam { return .logExam(exam) }
        let missed = sessions.dueCount
        if missed > 0 { return .reviewDue(missed) }
        if let begun = lessons.first(where: { $0.progress.hasStarted && !$0.isAtEnd }) { return .lesson(begun.lesson, hasStarted: true) }
        if plan.offer?.due.isEmpty == false { return .review }
        guard let first = lessons.first else { return .recall }
        guard first.isAtEnd else { return .lesson(first.lesson, hasStarted: false) }
        switch LessonNextStep.after(first.lesson, lessons: lessons, sessions: sessions) {
        case .resumeSession(let topicID): return .resumeSession(topicID: topicID)
        case .practice(let topicID): return .practice(topicID: topicID)
        case .lesson(let lesson, let hasStarted): return .lesson(lesson, hasStarted: hasStarted)
        case .today: return sessions.bank.standings(at: sessions.now).values.contains { $0.unused > 0 } ? .chooseTopic : .recall
        }
    }
}

/// Asks about the questions missed on a practice exam, from its own day until one is logged, the student says no, or two weeks pass.
@MainActor @Observable
public final class ExamLogPrompt {
    public static let key = "today.examLogDismissed"
    private let study: StudyModel
    private let exams: ExamPlanModel
    /// The day each exam had when it was dismissed, as `yyyy-MM-dd`. An exam moved to another day asks again.
    private var dismissed: [String: String]

    public init(study: StudyModel, exams: ExamPlanModel) {
        (self.study, self.exams) = (study, exams)
        dismissed = study.load(Self.key) ?? [:]
    }

    /// Older exams are left to Practice exams, so they never line up ahead of what is due.
    private static let days = 14

    /// The latest one taken, if it is recent and still to ask about.
    public var exam: PracticeExam? {
        guard !exams.mistakes.isUnreadable else { return nil }
        guard let latest = exams.exams.last(where: exams.canLogMistakes), exams.today <= latest.day.adding(days: Self.days) else { return nil }
        return exams.mistakes.count(latest.id) == 0 && dismissed[latest.id] != latest.day.description ? latest : nil
    }

    public var isExamDayOrDayAfter: Bool { exams.exams.contains { (0...1).contains(exams.today.days(since: $0.day)) } }

    /// Only the question goes away. The log stays open under Practice exams.
    public func dismiss(_ exam: PracticeExam) {
        var updated = dismissed.filter { exams.exam($0.key) != nil }
        updated[exam.id] = exam.day.description
        do { try study.store.saveSetting(Self.key, JSONEncoder().encode(updated)) } catch {
            study.saveFailed = true
            return
        }
        dismissed = updated
    }
}
