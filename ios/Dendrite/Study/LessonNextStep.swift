import DendriteCore

/// The one thing to do after a lesson, chosen from what is on this iPad.
enum LessonNextStep: Equatable {
    /// A session is already open, and only one can be.
    case resumeSession(topicID: String)
    case practice(topicID: String)
    case lesson(Lesson, hasStarted: Bool)
    case today

    @MainActor static func after(_ lesson: Lesson, lessons: [TutorModel], sessions: PracticeModel) -> LessonNextStep {
        if sessions.hasQuestions {
            if let open = sessions.session, open.ended == nil { return .resumeSession(topicID: open.topicID) }
            let standings = sessions.bank.standings(at: sessions.now)
            if let topicID = lesson.practiceTopicIDs.first(where: { standings[$0].map { $0.unused + $0.due > 0 } == true }) {
                return .practice(topicID: topicID)
            }
        }
        if let other = lessons.first(where: { $0.lesson != lesson && $0.solvedCount < $0.lesson.steps.count }) {
            return .lesson(other.lesson, hasStarted: other.progress.hasStarted)
        }
        return .today
    }
}
