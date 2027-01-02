import SwiftUI

/// The words about everything the tutor gets. Change them together with `TutorMemory`, `GapPrompt` and the chats' `instructions`.
/// If something is added, raise `TutorSharing.version`, so that she is asked again.
enum TutorSharingWords {
    static let title = "What your tutor gets"
    static let intro = "Your tutor can help more if it knows where you are. If you agree, Dendrite sends this to ChatGPT, along with what you write."
    static let memory = "Your open mix-ups and those sorted out lately, each with its topic and day, and up to three guesses you haven’t said yes to, marked as guesses. How your topics are going, by name, and what you last worked on. Notes you wrote or changed go in your own words, so anything you put in one is sent too."
    /// `notebook` is its name.
    static func rows(_ notebook: String) -> [(title: String, detail: String)] { [
        ("From \(notebook)", memory),
        ("What you ask about", "The topic or lesson, or the question with your answer and its explanation. In the two lessons with a chat, also up to three notes on what you studied."),
        ("What you missed, when you work on a gap", "The questions and cards you missed on that topic, your answers, why you missed it on practice exams, and Dendrite’s own notes on it."),
        ("Your conversation", "What you and your tutor write, screenshots you attach, and your tutor’s style."),
    ] }
    static let never = "other notes the app makes, such as from a score report or a practice exam, exam scores and score reports, exam names, dates and notes, drawings, or your tutor’s name, unless you write them in a note or a message yourself. Checking a drawing asks you separately."
    static let when = "It goes to OpenAI through your ChatGPT plan, and only when you use your tutor. You agree once. That holds until you turn it off in Profile, disconnect ChatGPT or sign in again. If you change or delete a note, the next message has it that way."
    static let without = "Without this, you can still chat, and your notes stay on this iPad. Working on a gap then goes on without your tutor."
}

/// Everything the tutor is sent, with one tap to agree or to turn it off.
struct TutorSharingPage: View {
    let gaps: GapModel
    let isDemo: Bool
    /// With one, all it is told can be seen too.
    var chat: TutorChat?
    /// After she agreed, or turned it off.
    var done: (_ isOn: Bool) -> Void = { _ in }
    @State private var showsExact = false

    var body: some View {
        let sharing = gaps.sharing, isOn = sharing.isOn
        Page {
            // "See exactly what's sent" in a chat leads here.
            let isExactFirst = chat?.isSharing == true
            if isExactFirst { exact }
            VStack(alignment: .leading, spacing: 16) {
                Text(TutorSharingWords.intro).fixedSize(horizontal: false, vertical: true)
                ForEach(TutorSharingWords.rows(gaps.notebook.title), id: \.title) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(.body.weight(.semibold))
                        Text(row.detail).font(.subheadline).foregroundStyle(Color.quiet)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("\(Text("Never sent:").bold()) \(TutorSharingWords.never)").font(.subheadline)
                    .padding(15).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
                Text(TutorSharingWords.when + (isDemo ? " In this demo, nothing leaves the iPad." : "")).font(.footnote).foregroundStyle(Color.quiet)
                if isOn {
                    Label("You agreed to this.", systemImage: "checkmark.circle").foregroundStyle(Color.ring)
                    Button("Turn it off") { gaps.turnOffSharing(); done(false) }.buttonStyle(.quiet)
                }
                Text(TutorSharingWords.without).font(.footnote).foregroundStyle(Color.quiet)
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
            if showsExact, !isExactFirst { exact } else if !isExactFirst { Button("See exactly what’s sent") { showsExact = true }.buttonStyle(.quiet) }
        }
        // Always in view, since the list is longer than the sheet.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isOn {
                Button("Agree") { if sharing.agree() { done(true) } }.buttonStyle(.primary).accessibilityHint("Lets Dendrite send this when you use your tutor")
                    .padding(.vertical, 12).frame(maxWidth: .infinity).background(Color.paper).overlay(alignment: .top) { Color.line.frame(height: 1) }
            }
        }
        .background(Color.canvas).foregroundStyle(Color.ink)
        .navigationTitle(TutorSharingWords.title).navigationBarTitleDisplayMode(.inline)
        // Agreeing puts another button in its place.
        .ignoresTapsAtFirst(isOn)
    }

    /// As it is now, in words and then as it goes out.
    @ViewBuilder private var exact: some View {
        let memory = gaps.sharing.memory(on: chat?.subject)
        if let memory { TutorMemoryCard(memory: memory, notebook: gaps.notebook.title) } else { Text("There is nothing to remember yet.").card() }
        if let chat, chat.isSharing { verbatim("With your next message, word for word", chat.instructions) } else if let memory { verbatim("The same, word for word", memory.background) }
    }

    private func verbatim(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).eyebrow()
            Text(verbatim: text).font(.footnote.monospaced()).textSelection(.enabled).accessibilityIdentifier("exact-memory")
        }
        .fixedSize(horizontal: false, vertical: true).card()
    }
}

/// The same as a sheet. However it closes, it doesn't come by itself again on this sign-in.
struct TutorSharingSheet: View {
    let gaps: GapModel
    let isDemo: Bool
    var chat: TutorChat?
    var agreed: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TutorSharingPage(gaps: gaps, isDemo: isDemo, chat: chat) { isOn in
                dismiss()
                if isOn { agreed() }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(gaps.sharing.isOn ? "Done" : "Not now") { dismiss() } } }
        }
        .onDisappear { gaps.sharing.decline() }
    }
}

/// What the tutor remembers, in words.
struct TutorMemoryCard: View {
    let memory: TutorMemory
    /// Its name.
    let notebook: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "From \(notebook)").eyebrow()
            notes("Open mix-ups", memory.open_mix_ups)
            notes("Sorted out lately", memory.sorted_out_lately)
            if let guesses = memory.unconfirmed_mix_ups {
                Text("Guesses you haven’t said yes to").font(.body.weight(.semibold))
                ForEach(Array(guesses.enumerated()), id: \.offset) { _, guess in
                    VStack(alignment: .leading, spacing: 2) { StudyText(guess.mix_up); Text(verbatim: guess.topic).font(.subheadline).foregroundStyle(Color.quiet) }.accessibilityElement(children: .combine)
                }
            }
            ForEach(Array(topics.enumerated()), id: \.offset) { _, line in Text("\(Text(line.0 + ":").bold()) \(line.1)").font(.subheadline) }
        }
        .fixedSize(horizontal: false, vertical: true).card()
    }

    private var topics: [(String, String)] {
        [("Needs work", memory.needs_work), ("Getting there", memory.getting_there), ("Right so far", memory.right_so_far), ("Strong", memory.strong)]
            .compactMap { title, names in names.map { (title, $0.joined(separator: ", ")) } } + (memory.last_worked_on.map { [("Last worked on", "\($0.topic), \($0.when)")] } ?? [])
    }

    @ViewBuilder private func notes(_ title: String, _ notes: [TutorMemory.Note]?) -> some View {
        if let notes {
            Text(title).font(.body.weight(.semibold))
            ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                VStack(alignment: .leading, spacing: 2) {
                    StudyText(note.mix_up)
                    Text(verbatim: "\(note.topic) · noted \(note.noted)" + (note.sorted_out.map { ", sorted out \($0)" } ?? "")).font(.subheadline).foregroundStyle(Color.quiet)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

extension View {
    /// Shows what the tutor gets, once for each sign-in, where she comes to use the tutor.
    func asksWhatToShare(_ sharing: TutorSharing, _ account: AppModel) -> some View { modifier(AsksWhatToShare(sharing: sharing, account: account)) }
}

private struct AsksWhatToShare: ViewModifier {
    let sharing: TutorSharing
    let account: AppModel
    @Environment(Navigation.self) private var navigation
    @Environment(Connectivity.self) private var network

    func body(content: Content) -> some View {
        let isDue = account.connection == .signedIn(plan: true) && account.activity == nil && !network.isOffline && navigation.sheet == nil && sharing.isUnanswered
        content.task(id: isDue) {
            // After the page has come in, and not while another sheet is still leaving.
            guard isDue, (try? await Task.sleep(for: .seconds(0.6))) != nil, navigation.sheet == nil, sharing.isUnanswered else { return }
            navigation.sheet = .sharing
        }
    }
}
