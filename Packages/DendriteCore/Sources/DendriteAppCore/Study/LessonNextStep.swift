import DendriteCore

/// The one thing to do after a lesson, chosen from what is on this iPad.
public enum LessonNextStep: Equatable {
    /// A session is already open, and only one can be.
    case resumeSession(topicID: String)
    case practice(topicID: String)
    case lesson(Lesson, hasStarted: Bool)
    case today

    @MainActor public static func after(_ lesson: Lesson, lessons: [TutorModel], sessions: PracticeModel) -> LessonNextStep {
        if sessions.hasQuestions {
            if let open = sessions.session, open.ended == nil { return .resumeSession(topicID: open.topicID) }
            let standings = sessions.bank.standings(at: sessions.now)
            // One she practiced today makes room for the next, also when it has more questions.
            // An answer to a question she hid since still counts.
            let record = sessions.bank.record, answered = Set(record.uses.filter { $0.optionID != nil }.map(\.sessionID))
            let practiced = Set(record.sessions.filter { session in
                answered.contains(session.id) && session.ended.map { sessions.now.days(since: $0) == 0 } == true
            }.map(\.topicID))
            if let topicID = lesson.practiceTopicIDs.first(where: { !practiced.contains($0) && standings[$0].map { $0.unused + $0.due > 0 } == true }) {
                return .practice(topicID: topicID)
            }
        }
        if let other = lessons.first(where: { $0.lesson != lesson && !$0.isAtEnd }) {
            return .lesson(other.lesson, hasStarted: other.progress.hasStarted)
        }
        return .today
    }
}
