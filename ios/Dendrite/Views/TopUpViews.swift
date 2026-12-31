import DendriteCore
import SwiftUI

private let manageUsage = URL(string: "https://chatgpt.com/settings/usage")!

/// The switch in Profile, off until the student turns it on.
struct TopUpSection: View {
    let model: TopUpModel

    var body: some View {
        Section {
            Toggle("Add new questions automatically", isOn: Binding(get: { model.isOn }, set: { model.setOn($0) }))
            if let status = model.status { Text(status).foregroundStyle(Color.quiet).accessibilityIdentifier("top-up-status") }
            // Always there, so the student can check paid credits before turning it on.
            Link("Manage usage", destination: manageUsage)
        } header: { Text("Practice questions") } footer: {
            Text("""
                When this is on, Dendrite asks ChatGPT for new questions by itself, without you tapping anything. It searches the web and uses your ChatGPT plan, for up to \(TopUpModel.dailyQuestions) questions in 24 hours. That can use up limits your tutor needs. You can turn it off at any time, and disconnecting ChatGPT turns it off too.

                It picks topics from what you practice, miss and log. It sends topic names and Dendrite’s own cards and questions, never your answers. No person checks the new questions, so they can be wrong.

                Dendrite can’t see or stop the use of paid credits. ChatGPT uses them only if you allow it under Manage usage.
                """)
        }
    }
}

/// The same status above the topics, while the switch is on.
struct TopUpNote: View {
    let model: TopUpModel

    var body: some View {
        if let status = model.status {
            Flow {
                Label(status, systemImage: "sparkles").foregroundStyle(Color.quiet).frame(minHeight: 44).accessibilityIdentifier("top-up-note")
                if model.isAtLimit { Link(destination: manageUsage) { Label("Manage usage", systemImage: "arrow.up.right") }.buttonStyle(.quiet) }
            }
        }
    }
}

/// Under the answer to a generated question.
struct GeneratedNote: View {
    var body: some View {
        Text("ChatGPT wrote and checked this question. No person has checked it, so it can be wrong. If it is, tap Looks wrong.")
            .font(.footnote).foregroundStyle(Color.quiet)
    }
}

extension BankQuestion.Origin {
    /// Follows a question's other labels. Empty for the ones that ship with the app.
    var label: String { self == .generated ? " · Made with ChatGPT" : "" }
}
