import DendriteCore
import SwiftUI

/// Where she is, and one thing to pick up. First on the Tutor page.
struct OutlookCard: View {
    let outlook: TutorOutlook
    @Environment(Navigation.self) private var navigation

    var body: some View {
        // Goes through her answers, so each once per update.
        let lines = [outlook.ahead, outlook.lastWorkedOn].compactMap { $0 }, pick = outlook.pick
        if !lines.isEmpty || pick != nil {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(lines, id: \.self) { Text(verbatim: $0).foregroundStyle(Color.quiet) }
                if let pick {
                    Text(verbatim: outlook.text(pick)).font(.body.weight(.semibold)).accessibilityIdentifier("tutor-pick")
                    Button { outlook.follow(pick, navigation) } label: { Label(outlook.button(pick), systemImage: "arrow.right").labelStyle(TrailingIcon()) }
                        .buttonStyle(.primary).padding(.top, 4).accessibilityHint(outlook.text(pick))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
            .accessibilityElement(children: .contain).accessibilityIdentifier("tutor-outlook")
        }
    }
}

/// Saved by a newer version, or damaged.
struct NotebookUnread: View {
    let notebook: NotebookModel
    @State private var confirms = false
    var body: some View {
        Text("This version of Dendrite can’t read your notes. They’re still saved, and nothing is written over them.").accessibilityIdentifier("notebook-unread")
        if notebook.canStartOver {
            Button("Start a new notebook") { confirms = true }.buttonStyle(.quiet)
                .confirmationDialog("Start a new notebook?", isPresented: $confirms, titleVisibility: .visible) {
                    Button("Start a new notebook") { notebook.startOver() }
                } message: { Text("The old one stays on this iPad and in your backups.") }
        }
    }
}

/// Writes a note, or changes one.
struct NoteSheet: View {
    let notebook: NotebookModel
    let catalog: TopicCatalog
    private let original: NoteDraft
    @State private var draft: NoteDraft
    @State private var confirmsDiscard = false
    @FocusState private var isWriting: Bool
    @Environment(\.dismiss) private var dismiss

    init(notebook: NotebookModel, catalog: TopicCatalog, draft: NoteDraft) {
        (self.notebook, self.catalog, original) = (notebook, catalog, draft)
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("For example: I mix up Km and Vmax.", text: $draft.sentence, axis: .vertical).lineLimit(2...6).focused($isWriting)
                        .accessibilityLabel("What you mix up").accessibilityIdentifier("note-text")
                } header: { Text("What you mix up, in one sentence") } footer: {
                    if draft.sentence.count > MixUpNotebook.maximumSentence {
                        Text("That’s \(draft.sentence.count) characters. Shorten it to \(MixUpNotebook.maximumSentence) to save it.").foregroundStyle(Color.sideChain)
                    }
                }
                if original.noticedID == nil { Section {
                    NavigationLink {
                        NoteTopicPicker(catalog: catalog, topicID: draft.point?.topicID) { if $0 != draft.point?.topicID { draft.point = .init(topicID: $0) } }
                    } label: {
                        Text(verbatim: draft.point.flatMap { catalog.topic($0.topicID)?.name } ?? "Choose a topic")
                            .foregroundStyle(draft.point == nil ? Color.quiet : Color.ink).frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("note-topic")
                } header: { Text("Topic") } }
                if let topicID = draft.point?.topicID {
                    let ideas = notebook.ideas(on: topicID)
                    if !ideas.isEmpty { parts(ideas, of: topicID) }
                }
            }
            .navigationTitle(original.entryID == nil && original.noticedID == nil ? "New note" : "Change note").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: leave).confirmationDialog("Leave without saving?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                        Button("Leave without saving", role: .destructive) { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { if notebook.save(draft) { dismiss() } }.disabled(!notebook.canSave(draft)) }
            }
        }
        .task { await notebook.update() }
        .interactiveDismissDisabled(draft != original)
        .keys([.escape("Cancel", leave)])
    }

    private func leave() { if draft != original { confirmsDiscard = true } else { dismiss() } }

    private func parts(_ ideas: [StudyIdea], of topicID: String) -> some View {
        Section {
            part("The whole topic", isOn: draft.point?.ideaID == nil) { draft.point = .init(topicID: topicID) }
            ForEach(ideas) { idea in part(idea.name, isOn: draft.point?.ideaID == idea.id) { draft.point = .init(topicID: topicID, subtopic: idea.name, ideaID: idea.id) } }
        } header: { Text("Which part, if you know") } footer: { Text("With a part, a right answer to a new question on it can sort the note out.") }
    }

    private func part(_ name: String, isOn: Bool, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack {
                Text(verbatim: name)
                Spacer(minLength: 8)
                if isOn { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .foregroundStyle(Color.ink).multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct NoteTopicPicker: View {
    let catalog: TopicCatalog
    let topicID: String?
    let pick: (String) -> Void
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if text.allSatisfy(\.isWhitespace) {
                ForEach(Subject.allCases) { subject in Section(subject.title) { ForEach(catalog.topics(in: subject)) { row($0) } } }
            } else {
                let found = catalog.search(text)
                if found.isEmpty { Text("No topic matches. Try another word for it, or a broader one.").foregroundStyle(Color.quiet) }
                ForEach(found) { row($0.topic) }
            }
        }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search topics").autocorrectionDisabled()
        .navigationTitle("Topic").navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ topic: TopicCatalog.Topic) -> some View {
        Button { pick(topic.id); dismiss() } label: {
            HStack {
                Text(verbatim: topic.name)
                Spacer(minLength: 8)
                if topicID == topic.id { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .foregroundStyle(Color.ink).multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(topicID == topic.id ? .isSelected : [])
    }
}

/// One new question on something she mixed up before.
struct ComebackPage: View {
    let gaps: GapModel
    let entryID: String
    @Environment(Navigation.self) private var navigation
    @State private var isOver = false
    @AccessibilityFocusState private var isAtTop: Bool

    private var notebook: NotebookModel { gaps.notebook }
    private var comeback: NotebookModel.Comeback? { notebook.comeback.flatMap { $0.entryID == entryID ? $0 : nil } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Close", systemImage: "xmark") { navigation.back() }.buttonStyle(.quiet).fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 40).padding(.vertical, 12)
            ScrollViewReader { scroll in Page {
                VStack(alignment: .leading, spacing: 18) { content }
                    .fixedSize(horizontal: false, vertical: true).card().frame(maxWidth: 820).frame(maxWidth: .infinity)
                    .id("top").accessibilityFocused($isAtTop)
            }
            .onChange(of: isOver) { scroll.scrollTo("top", anchor: .top); isAtTop = true } }
        }
        .ignoresTapsAtFirst(isOver)
        .onAppear { notebook.open(entryID) }
        // Its note changes with the answer, before she reads on.
        .onChange(of: comeback?.run.answer) { notebook.refresh() }
        .keys((isOver ? KeyAction.go("Done") { navigation.back() } : []) + [.escape("Close") { navigation.back() }], shown: isOver)
    }

    @ViewBuilder private var content: some View {
        if let blocking = gaps.blocking {
            GapBlocked(name: blocking)
        } else if let comeback, comeback.run.question != nil {
            if isOver { end(comeback) } else {
                if comeback.run.answer == nil, let entry = notebook.notebook.entry(entryID) {
                    Text(verbatim: notebook.reason(entry) + (comeback.isSamePoint ? "" : " There’s no new question on exactly this, so here is one on the same topic, as practice.")).foregroundStyle(Color.quiet)
                }
                RunCard(run: comeback.run, title: notebook.notebook.entry(entryID).map(notebook.topic) ?? "New question", aside: "On your own", hide: notebook.hideQuestion) { isOver = true }
            }
        } else {
            Text("Nothing to try right now").font(.display(28)).accessibilityAddTraits(.isHeader)
            Text("There’s no new question for this note today. It stays in the notebook.")
            Button("Done") { navigation.back() }.buttonStyle(.primary)
        }
    }

    @ViewBuilder private func end(_ comeback: NotebookModel.Comeback) -> some View {
        let entry = notebook.notebook.entry(entryID), result = notebook.outcome(comeback)?.result
        Text(result == .right ? "You got this right in a new question" : result == .practice ? "That was practice on this topic" : "This one stays open").font(.display(34, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("comeback-result")
        if let entry {
            Text("Your note").eyebrow()
            StudyText(entry.sentence).font(.body.weight(.semibold))
            Text(verbatim: notebook.state(entry))
            if result == .practice { Text("It wasn’t about exactly what you noted, so your note stays as it is.").foregroundStyle(Color.quiet) }
        }
        Flow {
            Button("Done") { navigation.back() }.buttonStyle(.primary)
            if let entry, entry.state == .sortedOut { Button("Keep it open") { notebook.reopen(entry) }.buttonStyle(.quiet) }
            Button("Open notebook") { navigation.openNotebook(entryID) }.buttonStyle(.quiet)
        }
    }
}
