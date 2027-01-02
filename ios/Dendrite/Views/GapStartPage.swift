import DendriteCore
import SwiftUI

/// Before work on a topic starts: what it is, and exactly what the tutor would be told. Nothing is sent from here until she starts, and the
/// first time agrees to what the tutor gets.
struct GapStartPage: View {
    let gaps: GapModel
    let guided: GuidedLessonShelf
    let account: AppModel
    let topicID: String
    /// Fixed while the page is open, so what she reads is what is sent.
    @State private var material: GapMaterial?
    @State private var shown: GapShown?
    @State private var asks = false
    @Environment(Navigation.self) private var navigation
    @Environment(Connectivity.self) private var network

    private var isConnected: Bool { account.connection == .signedIn(plan: true) }
    private var needsPlanUse: Bool { account.connection == .signedIn(plan: false) }
    private var canJoin: Bool { isConnected && !network.isOffline }

    var body: some View {
        let standing = gaps.standing(topicID)
        Page {
            BackRow { VStack(alignment: .leading, spacing: 12) {
                Text(standing?.topic.name ?? "").font(.display(40, relativeTo: .largeTitle)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if let offer = gaps.offer(on: topicID) {
                    Flow {
                        StrengthLabel(strength: offer.standing.strength)
                        Text(offer.evidence).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } }
            if let material {
                Columns {
                    plan(material)
                } trailing: {
                    if canJoin { GapShared(material: material, isDemo: account.mode == .mock, hasAgreed: gaps.sharing.isOn, isBlocked: gaps.blocking != nil) { shown = gaps.shown(material) } } else { nothingShared }
                }
            } else {
                Text("There is nothing to go over on this topic now.").card()
            }
        }
        // Going online, or connecting, brings up other buttons.
        .ignoresTapsAtFirst(canJoin)
        .onAppear { if material == nil { material = gaps.material(topicID) } }
        // The lessons can still be loading right after the app opens.
        .onChange(of: guided.lessons.count) { material = gaps.material(topicID) }
        .sheet(item: $shown, onDismiss: gaps.closedShown) { GapSharedSheet(shown: $0).preferredColorScheme(.light).tint(.evergreen).staysOpenAtFirst() }
        .sheet(isPresented: $asks) {
            TutorSharingSheet(gaps: gaps, isDemo: account.mode == .mock) { if let material { start(material, .tutor) } }.closesWithEscape().preferredColorScheme(.light).tint(.evergreen).staysOpenAtFirst()
        }
    }

    private func plan(_ material: GapMaterial) -> some View {
        let lesson = guided.lesson(on: topicID), new = gaps.newCount(topicID)
        let questions = (new == 0 ? "See what comes back" : "Try \(TopicCatalog.items(new, "new question"))", new == 0 ? "You’ve answered every question here" : "On your own. Dendrite grades \(new == 1 ? "it" : "them")")
        let own = ("Go over what you missed", "\(material.count), with explanations")
        let steps = canJoin ? [("Find the mix-up", "Look at what you missed"), ("Fix it", "One or two short ideas"), questions]
            : [lesson.map { ("Take the lesson", "\($0.title) · about \($0.minutes) min") } ?? own, questions]
        return VStack(alignment: .leading, spacing: 18) {
            Text(canJoin ? "Work on your gaps with your tutor" : "Work on your gaps").font(.display(25)).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .center, spacing: 14) {
                        StepNumber(number: index + 1, state: .idle)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.0).font(.body.weight(.semibold))
                            Text(step.1).font(.subheadline).foregroundStyle(Color.quiet)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if network.isOffline {
                GapNote("You’re offline, so your tutor can’t join. This works without it.", icon: "wifi.slash")
            } else if !isConnected {
                GapNote(needsPlanUse ? "Allow plan use in Profile to work with your tutor. This works without it." : "Connect ChatGPT to work with your tutor. This works without it.", icon: "info.circle")
            }
            if let blocking = gaps.blocking {
                GapBlocked(name: blocking)
            } else {
                if let open = gaps.open, open.topicID != topicID {
                    Text("This replaces your open work on \(open.material.topic). The answers you gave there stay.").font(.subheadline).foregroundStyle(Color.quiet)
                }
                // Right after a restore, the session in the backup is still being looked up.
                Flow { buttons(material, lesson) }.disabled(!gaps.isReady)
            }
            Text((canJoin ? "About 15 min. " : "") + "You can close it and continue later.").font(.footnote).foregroundStyle(Color.quiet)
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    @ViewBuilder private func buttons(_ material: GapMaterial, _ lesson: GuidedLesson?) -> some View {
        let alone = Button("Go over what you missed") { start(material, .alone) }
        if canJoin {
            Button("Start with your tutor") { if gaps.sharing.isOn { start(material, .tutor) } else { asks = true } }.buttonStyle(.primary)
            if let lesson { Button("Use the lesson instead") { start(material, .lesson, lesson) }.buttonStyle(.quiet) } else { alone.buttonStyle(.quiet) }
        } else {
            if let lesson {
                Button("Start the lesson") { start(material, .lesson, lesson) }.buttonStyle(.primary)
                alone.buttonStyle(.quiet)
            } else {
                alone.buttonStyle(.primary)
            }
            if !isConnected, !network.isOffline { Button(needsPlanUse ? "Allow plan use" : "Connect ChatGPT") { navigation.sheet = .profile }.buttonStyle(.quiet) }
        }
    }

    private func start(_ material: GapMaterial, _ way: GapSession.Way, _ lesson: GuidedLesson? = nil) {
        if gaps.start(material, way) { navigation.startGap(lesson: lesson) }
    }

    private var nothingShared: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nothing is shared").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("This all stays on your iPad.").foregroundStyle(Color.quiet)
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }
}

/// Only one study session can be open, and both could ask the same question.
struct GapBlocked: View {
    let name: String
    /// The open session waits for an answer that the page would give away.
    var isSameQuestion = false
    @Environment(Navigation.self) private var navigation
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isSameQuestion ? "Your session on \(name) is asking one of these questions, and this page shows its answer. Finish or end that session first." : "Finish your session on \(name) first.").fixedSize(horizontal: false, vertical: true)
            Button("Resume session") { navigation.openPractice() }.buttonStyle(.quiet)
        }
    }
}

struct GapNote: View {
    let text, icon: String
    init(_ text: String, icon: String) { (self.text, self.icon) = (text, icon) }
    var body: some View {
        Label(text, systemImage: icon).fixedSize(horizontal: false, vertical: true)
            .padding(15).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xF2F0E8), in: .rect(cornerRadius: 16))
    }
}

/// What the tutor will be told, in short.
struct GapShared: View {
    let material: GapMaterial
    let isDemo: Bool
    let hasAgreed: Bool
    /// A study session is open, and it can ask one of these.
    var isBlocked = false
    let showAll: () -> Void
    @Environment(Navigation.self) private var navigation

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What ChatGPT will see").font(.display(25)).accessibilityAddTraits(.isHeader)
            ForEach(GapDisclosure.rows(material, navigation.notebookTitle), id: \.title) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).font(.subheadline.weight(.semibold))
                    Text(row.detail).font(.subheadline).foregroundStyle(Color.quiet)
                }
                .accessibilityElement(children: .combine)
            }
            VStack(alignment: .leading, spacing: 6) {
                Button("See exactly what’s sent", action: showAll).buttonStyle(.quiet).disabled(isBlocked)
                Text(isBlocked ? "It shows the right answers, so finish your open session first." : "It shows the right answers, so these won’t come up again until tomorrow.").font(.footnote).foregroundStyle(Color.quiet)
            }
            Text("\(Text("Never sent:").bold()) \(GapDisclosure.never)").font(.subheadline)
                .padding(15).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
            Text((hasAgreed ? GapDisclosure.agreed : GapDisclosure.when) + (isDemo ? " In this demo, nothing leaves the iPad." : "")).font(.footnote).foregroundStyle(Color.quiet)
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }
}

/// The words about sharing. Change them together with `GapPrompt`.
enum GapDisclosure {
    static let never = TutorSharingWords.never
    static let when = "It goes to OpenAI through your ChatGPT plan. The first time, your tutor starts only after you agree to what it gets."
    static let agreed = "It goes to OpenAI through your ChatGPT plan, as you agreed. You can turn that off in Profile."

    static func rows(_ material: GapMaterial, _ notebook: String = "Your tutor’s notebook") -> [(title: String, detail: String)] {
        [
            ("The topic", material.topic),
            ("What you missed on it", "\(material.count), with the answers you gave"),
            material.examReasons.isEmpty ? nil : ("Why you missed it on a practice exam", material.examReasons.map { "“\($0)”" }.joined(separator: ", ")),
            ("Dendrite’s own notes on this topic", material.lesson == nil ? "The checked answers and explanations" : "The checked lesson, answers and explanations"),
            ("From \(notebook)", TutorSharingWords.memory),
            ("This conversation", "What you type here, and the style you chose for your tutor"),
        ].compactMap { $0 }
    }
}

/// What the sheet shows, fixed when it opens: only what was recorded as gone over.
struct GapShown: Identifiable {
    let material: GapMaterial
    let memory: TutorMemory?
    let request: ChatPrompt
    let id = UUID()
}

/// Every item in full, and then the first request word for word.
struct GapSharedSheet: View {
    let shown: GapShown
    private var material: GapMaterial { shown.material }
    private var request: ChatPrompt { shown.request }
    @Environment(\.dismiss) private var dismiss

    @Environment(Navigation.self) private var navigation: Navigation?
    var body: some View {
        NavigationStack {
            Page {
                Text("The next requests hold the same as it is then, and what you and your tutor write here.").foregroundStyle(Color.quiet)
                ForEach(Array(material.missed.enumerated()), id: \.element.id) { index, item in
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(item.isCard ? "Card" : "Question") · \(index + 1) of \(material.missed.count)").eyebrow()
                        StudyText(item.prompt)
                        ForEach(item.options, id: \.self) { StudyText("• " + $0).font(.subheadline) }
                        line(item.isCard ? "Your answer" : "You chose", item.chosen ?? (item.sawAnswer ? "You asked to see the answer" : "Only that you missed it"))
                        if !item.answer.isEmpty { line("Right answer", item.answer) }
                        line("Explanation", item.explanation)
                        if let idea = item.idea { line("Idea", idea) }
                        if let mixUp = item.mixUp { line("Common mix-up", mixUp) }
                    }
                    .fixedSize(horizontal: false, vertical: true).card()
                }
                if !material.examReasons.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Practice exam").eyebrow()
                        line("Why you missed this topic", material.examReasons.joined(separator: ", "))
                        Text("The exam’s name, its date and your notes aren’t sent.").foregroundStyle(Color.quiet)
                    }
                    .fixedSize(horizontal: false, vertical: true).card()
                }
                if let lesson = material.lesson {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("The checked lesson").eyebrow()
                        StudyText(lesson.title).font(.body.weight(.semibold))
                        StudyText(lesson.goal)
                        line("Common mix-up", lesson.mixUp)
                        ForEach(lesson.teaching + lesson.summary, id: \.self) { StudyText($0) }
                    }
                    .fixedSize(horizontal: false, vertical: true).card()
                }
                if let memory = shown.memory { TutorMemoryCard(memory: memory, notebook: navigation?.notebookTitle ?? "your tutor’s notebook") }
                VStack(alignment: .leading, spacing: 10) {
                    Text("The first request, word for word").eyebrow()
                    Text(verbatim: Self.exact(request)).font(.footnote.monospaced()).textSelection(.enabled).accessibilityIdentifier("exact-request")
                }
                .fixedSize(horizontal: false, vertical: true).card()
            }
            .background(Color.canvas).foregroundStyle(Color.ink)
            .navigationTitle("What’s sent").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func line(_ title: String, _ text: String) -> some View { Text("\(Text(title + ":").bold()) \(Text(verbatim: text.keepingFormulasTogether))").font(.subheadline) }

    /// The instructions, the messages and the form of the reply. The request adds only the model's name.
    static func exact(_ request: ChatPrompt) -> String {
        let messages = request.turns.map { "\($0.isStudent ? "You" : "Tutor"): \($0.text)" }
        let form = request.format.map { ["Form of the reply (\($0.name)):\n" + String(decoding: $0.schema, as: UTF8.self)] } ?? []
        return ([request.instructions] + messages + form).joined(separator: "\n\n")
    }
}
