import SwiftUI

/// The tutor on one answered question. It is a sheet, so the session stays underneath exactly as it was, with its time paused.
struct QuestionTutorSheet: View {
    let study: StudyModel
    let account: AppModel
    let topUps: TopUpModel
    let chat: QuestionChat
    @Environment(\.dismiss) private var dismiss
    @State private var showsProfile = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                Page {
                    question
                    Conversation(study: study, account: account, tutor: chat, connect: { showsProfile = true }) {
                        withAnimation { scroll.scrollTo(Conversation.composerID, anchor: .bottom) }
                    }
                }
            }
            .background(Color.canvas).foregroundStyle(Color.ink)
            .navigationTitle("Your question").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .modifier(RoomForTyping())
        // Over this sheet rather than in its place, so connecting leads back to the question.
        .sheet(isPresented: $showsProfile) { ProfileSheet(study: study, account: account, topUps: topUps).closesWithEscape().preferredColorScheme(.light).tint(.evergreen) }
    }

    private var question: some View {
        let answered = chat.answered
        return VStack(alignment: .leading, spacing: 12) {
            Text(answered.topic + answered.origin.label).eyebrow()
            StudyText(answered.content.prompt).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            StudyText("Your answer\(answered.wasHinted ? ", after a hint" : ""): \(answered.answer)" + (answered.isRight ? "" : "\nCorrect answer: \(answered.key)"))
            StudyText(answered.content.explanation).foregroundStyle(Color.quiet)
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }
}

/// A taller sheet leaves space to read above the keyboard. iPadOS 17 keeps its usual size.
private struct RoomForTyping: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) { content.presentationSizing(.page) } else { content }
    }
}
