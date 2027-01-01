import SwiftUI

/// Ends a lesson with one thing to do.
struct NextStep: View {
    let step: LessonNextStep
    let sessions: PracticeModel
    @Environment(Navigation.self) private var navigation
    static let id = "next-step"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider().padding(.vertical, 4)
            Text("Next step").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text(detail).fixedSize(horizontal: false, vertical: true)
            Button(action: follow) { Label(title, systemImage: "arrow.right").labelStyle(TrailingIcon()) }.buttonStyle(.primary)
        }
        .id(Self.id)
        .keys(KeyAction.go(title, follow))
    }

    private var detail: String {
        switch step {
        case .resumeSession(let topicID): "You have a study session open on \(sessions.name(of: topicID))."
        case .practice(let topicID): "Try some questions on \(sessions.name(of: topicID))."
        case .lesson(let lesson, let hasStarted): hasStarted ? "You’ve started \(lesson.title) but not finished it." : "\(lesson.title) goes well with this lesson."
        case .today: "You’ve reached the end of this lesson."
        }
    }

    private var title: String {
        switch step {
        case .resumeSession: "Resume session"
        case .practice: "Practice this topic"
        case .lesson(let lesson, let hasStarted): "\(hasStarted ? "Resume" : "Start") \(lesson.title)"
        case .today: "Back to Today"
        }
    }

    private func follow() {
        switch step {
        case .resumeSession: navigation.openPractice()
        case .practice(let topicID):
            sessions.suggest(topicID)
            navigation.openPractice()
        case .lesson(let lesson, _): navigation.open(lesson)
        case .today: navigation.destination = .today
        }
    }
}
