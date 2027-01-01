import DendriteCore
import SwiftUI

/// The way into an exam's log, on the exam's own page. A log stays open to an exam that was moved to a later day.
struct MistakeSection: View {
    let plan: ExamPlanModel
    let exam: PracticeExam

    var body: some View {
        if plan.mistakes.isUnreadable {
            Section("Mistakes") { UnreadableLog() }
        } else if plan.canLogMistakes(exam) || plan.mistakes.count(exam.id) > 0 {
            Section {
                NavigationLink(value: ExamPlanSheet.Page.mistakes(exam.id)) {
                    Text(plan.mistakes.countText(exam.id) ?? "Log the questions you missed").frame(minHeight: 44)
                }
            } header: { Text("Mistakes") } footer: {
                if plan.mistakes.count(exam.id) == 0 { Text("A few taps for each question: the topic, and why you missed it.") }
            }
        }
    }
}

private struct UnreadableLog: View {
    var body: some View {
        Text("Your logged mistakes can’t be read right now. Nothing was changed. Close Dendrite and open it again, and check TestFlight for an update.")
    }
}

/// Logs whose exam is no longer in the calendar, so deleting an exam never hides them.
struct RemovedExamLogs: View {
    let plan: ExamPlanModel

    var body: some View {
        let exams = plan.removedExams
        if plan.mistakes.isUnreadable {
            Section("Logged mistakes") { UnreadableLog() }
        } else if !exams.isEmpty {
            Section(plan.isUnreadable ? "Logged mistakes" : "Mistakes from exams not in your plan") {
                ForEach(exams) { exam in
                    NavigationLink(value: ExamPlanSheet.Page.mistakes(exam.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: exam.name).font(.body.weight(.semibold))
                            Text([exam.day?.withWeekday, plan.mistakes.countText(exam.id)].compactMap { $0 }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(Color.quiet)
                        }
                        .padding(.vertical, 4).accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// One exam's log: what it adds up to, then each question.
struct MistakesPage: View {
    let plan: ExamPlanModel
    let examID: String
    @Environment(\.dismiss) private var dismiss
    @State private var editor: MistakeEditor?
    @State private var showsAllTopics = false
    @State private var confirmsDelete = false
    @State private var deleting: ExamMistake?
    @State private var problem: MistakeEditor.Problem?
    private static let topicLimit = 6

    private var mistakes: MistakeLogModel { plan.mistakes }

    var body: some View {
        let (exam, removed) = (plan.exam(examID), plan.removedExams.first { $0.id == examID })
        let entries = mistakes.entries(examID)
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: exam?.name ?? removed?.name ?? "Practice exam").font(.body.weight(.semibold))
                    Text([(exam?.day ?? removed?.day)?.withWeekday, mistakes.countText(examID) ?? "Nothing logged yet"].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Color.quiet)
                }
                .accessibilityElement(children: .combine)
                if let exam, plan.canLogMistakes(exam) {
                    Button(mistakes.draft(for: examID) == nil ? "Log a missed question" : "Finish the question you started") { edit(nil) }.buttonStyle(.primary).padding(.vertical, 4)
                }
            }
            if !entries.isEmpty {
                summary(mistakes.log.summary(of: examID))
                Section("Questions") {
                    ForEach(entries) { mistake in
                        Button { edit(mistake) } label: { MistakeRow(mistakes: mistakes, mistake: mistake) }
                            .buttonStyle(.plain).accessibilityHint("Opens it to change or delete")
                            // Without the destructive role, which would remove the row before the student confirms.
                            .swipeActions(allowsFullSwipe: false) { if plan.canDeleteMistakes { Button("Delete") { deleting = mistake }.tint(.red) } }
                            .confirmationDialog("Delete this logged question?", isPresented: Binding(get: { deleting == mistake }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { if !mistakes.delete(mistake) { problem = .delete } }
                            } message: { Text("This can’t be undone.") }
                    }
                }
            }
            if removed != nil, plan.canDeleteMistakes {
                Section {
                    Button("Delete this log", role: .destructive) { confirmsDelete = true }
                        .confirmationDialog("Delete these logged mistakes?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button("Delete log", role: .destructive) { if !mistakes.deleteLog(of: examID) { problem = .delete } }
                        } message: { Text("This can’t be undone.") }
                }
            }
        }
        .navigationTitle("Mistakes").navigationBarTitleDisplayMode(.inline)
        // Nothing is left to show or add once a removed exam's last mistake is deleted.
        .onChange(of: exam == nil && entries.isEmpty) { _, isGone in if isGone { dismiss() } }
        .problemAlert($problem)
        .sheet(item: $editor) { MistakeSheet(editor: $0, canDelete: plan.canDeleteMistakes).preferredColorScheme(.light).tint(.evergreen) }
    }

    private func edit(_ mistake: ExamMistake?) {
        editor = MistakeEditor(mistakes, examID: examID, exam: plan.exam(examID), changing: mistake)
    }

    @ViewBuilder private func summary(_ summary: MistakeLog.Summary) -> some View {
        Section("Why") { ForEach(summary.reasons, id: \.value) { row($0.value.title, $0.count) } }
        Section("By topic") {
            ForEach(showsAllTopics ? summary.topics : Array(summary.topics.prefix(Self.topicLimit)), id: \.value) { row(mistakes.topicName($0.value), $0.count) }
            if summary.topics.count > Self.topicLimit {
                Button(showsAllTopics ? "Show fewer" : "Show all \(summary.topics.count) topics") { showsAllTopics.toggle() }.frame(minHeight: 44)
            }
            if summary.withoutTopic > 0 { row(ExamSection.cars.title, summary.withoutTopic) }
        }
    }

    private func row(_ title: String, _ count: Int) -> some View {
        LabeledContent { Text(count.formatted()).monospacedDigit() } label: { Text(verbatim: title) }
    }
}

private struct MistakeRow: View {
    let mistakes: MistakeLogModel
    let mistake: ExamMistake

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: mistakes.title(of: mistake)).font(.body.weight(.semibold))
            Text([mistake.topicID == nil ? nil : mistake.section.title, mistake.reason.title].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(Color.quiet)
            if mistakes.draft(for: mistake.examID, changing: mistake) != nil { Text("You have unsaved changes").font(.subheadline.weight(.medium)) }
            if !mistake.note.isEmpty { Text(verbatim: mistake.note).font(.subheadline) }
        }
        .foregroundStyle(Color.ink).multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The form by itself, for an exam with nothing logged yet. Done leads back to where it was opened.
struct LogMistakeSheet: View {
    let plan: ExamPlanModel
    @State private var editor: MistakeEditor

    init(plan: ExamPlanModel, examID: String) {
        self.plan = plan
        _editor = State(initialValue: MistakeEditor(plan.mistakes, examID: examID, exam: plan.exam(examID)))
    }

    var body: some View { MistakeSheet(editor: editor, canDelete: plan.canDeleteMistakes) }
}

/// Logs one question after another, or changes one.
private struct MistakeSheet: View {
    @Bindable var editor: MistakeEditor
    let canDelete: Bool
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isWriting: Bool
    @State private var confirmsDiscard = false
    @State private var confirmsDelete = false

    private var mistakes: MistakeLogModel { editor.mistakes }
    private var isNew: Bool { editor.original == nil }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                Form {
                    if let last = editor.last {
                        Section {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: last).font(.body.weight(.semibold))
                                    Text("Logged. Add the next one, or tap Done.").font(.subheadline).foregroundStyle(Color.quiet)
                                }
                            } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.ring) }
                            .accessibilityElement(children: .combine)
                        }
                        .id("top")
                    }
                    choices("Section", ExamSection.allCases, \.title, $editor.draft.section)
                    if let section = editor.draft.section, section.hasTopics {
                        Section("Topic") {
                            NavigationLink {
                                TopicPicker(mistakes: mistakes, section: section, examID: editor.examID, topicID: $editor.draft.topicID)
                            } label: {
                                Text(verbatim: editor.draft.topicID.map(mistakes.topicName) ?? "Choose a topic")
                                    .foregroundStyle(editor.draft.topicID == nil ? Color.quiet : Color.ink).frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("mistake-topic")
                        }
                    }
                    choices("Why did you miss it?", MistakeReason.allCases, \.title, $editor.draft.reason)
                    Section {
                        TextField("What to remember next time", text: $editor.draft.note, axis: .vertical).lineLimit(2...5).focused($isWriting).accessibilityIdentifier("mistake-note")
                        if !editor.isKept {
                            Label("This can’t be kept if the app closes. Save it before you leave, and check that the iPad has free storage.", systemImage: "exclamationmark.circle")
                                .font(.subheadline).foregroundStyle(Color.sideChain)
                        }
                    } header: {
                        // Above the field, where the keyboard cannot hide why Save is off.
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Note, if you want one")
                            if let count = editor.noteCount {
                                Text(count).font(.subheadline).monospacedDigit().foregroundStyle(editor.draft.isTooLong ? Color.sideChain : Color.quiet)
                                    .accessibilityIdentifier("mistake-note-count")
                            }
                        }
                    } footer: {
                        Text("Use your own words and leave out the question itself. Exam questions are copyrighted.")
                    }
                    if !isNew, canDelete {
                        Section {
                            Button("Delete", role: .destructive) { confirmsDelete = true }
                                .confirmationDialog("Delete this logged question?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                                    Button("Delete", role: .destructive) { if editor.delete() { dismiss() } }
                                } message: { Text("This can’t be undone.") }
                        }
                    }
                }
                .onChange(of: editor.savedCount) {
                    isWriting = false
                    if let last = editor.last { AccessibilityNotification.Announcement("Logged \(last)").post() }
                    withAnimation { scroll.scrollTo("top", anchor: .top) }
                }
            }
            .navigationTitle(isNew ? "Missed question" : "Change logged question").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isNew ? "Done" : "Cancel", action: leave)
                        .confirmationDialog("Leave without saving?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button("Leave without saving", role: .destructive) { editor.discard(); dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { if editor.save() { dismiss() } }.disabled(!editor.canSave)
                }
            }
            .problemAlert($editor.problem)
        }
        .interactiveDismissDisabled(editor.hasUnsaved)
        .keys([.escape(isNew ? "Done" : "Cancel", leave)])
    }

    private func leave() { if editor.hasUnsaved { confirmsDiscard = true } else { dismiss() } }

    private func choices<Value: Hashable>(_ title: String, _ values: [Value], _ name: KeyPath<Value, String>, _ choice: Binding<Value?>) -> some View {
        Section(title) {
            Flow {
                ForEach(values, id: \.self) { value in
                    Button(value[keyPath: name]) { choice.wrappedValue = value }
                        .buttonStyle(.quiet(selected: choice.wrappedValue == value))
                        .accessibilityAddTraits(choice.wrappedValue == value ? .isSelected : [])
                }
            }
        }
    }
}

extension View {
    /// Shown by the screen it happened on. The app's own alert sits under every sheet and would close them.
    fileprivate func problemAlert(_ problem: Binding<MistakeEditor.Problem?>) -> some View {
        alert(problem.wrappedValue?.title ?? "", isPresented: Binding(get: { problem.wrappedValue != nil }, set: { if !$0 { problem.wrappedValue = nil } }), presenting: problem.wrappedValue) { _ in
        } message: { Text($0.message) }
    }
}

private struct TopicPicker: View {
    let mistakes: MistakeLogModel
    let section: ExamSection
    let examID: String
    @Binding var topicID: String?
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isSearchOpen = false

    var body: some View {
        let isSearching = !text.trimmingCharacters(in: .whitespaces).isEmpty
        let groups = isSearching ? mistakes.search(text, in: section) : mistakes.groups(in: section, examID: examID)
        List {
            if groups.isEmpty { Text("No topic matches. Try another word for it, or a broader one.").foregroundStyle(Color.quiet) }
            ForEach(groups) { group in
                Section(group.name) {
                    ForEach(group.topics) { topic in
                        Button { pick(topic) } label: { row(topic, showsPlace: isSearching || topic.parentID != nil) }
                            .buttonStyle(.plain).accessibilityAddTraits(topicID == topic.id ? .isSelected : [])
                    }
                }
            }
        }
        .keys([KeyAction(title: "Search topics", key: "f", modifiers: .command) { isSearchOpen = true }])
        .searchable(text: $text, isPresented: $isSearchOpen, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search topics")
        .autocorrectionDisabled()
        .navigationTitle("Topic").navigationBarTitleDisplayMode(.inline)
    }

    /// An open search bar would stay over the form's own buttons, so it closes first.
    private func pick(_ topic: Syllabus.Entry) {
        topicID = topic.id
        guard isSearchOpen else { return dismiss() }
        isSearchOpen = false
        Task { dismiss() }
    }

    private func row(_ topic: Syllabus.Entry, showsPlace: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: topic.name)
                if showsPlace { Text(verbatim: mistakes.place(of: topic)).font(.subheadline).foregroundStyle(Color.quiet) }
            }
            Spacer(minLength: 8)
            if topicID == topic.id { Image(systemName: "checkmark").accessibilityHidden(true) }
        }
        .foregroundStyle(Color.ink).multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
