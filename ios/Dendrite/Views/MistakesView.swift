import DendriteCore
import SwiftUI

/// The way into an exam's log, on the exam's own page. A log stays open to an exam that was moved to a later day.
struct MistakeSection: View {
    let plan: ExamPlanModel
    let exam: PracticeExam

    var body: some View {
        if plan.canLogMistakes(exam) || plan.mistakes.count(exam.id) > 0 {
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

/// Logs whose exam is no longer in the calendar, so deleting an exam never hides them.
struct RemovedExamLogs: View {
    let plan: ExamPlanModel

    var body: some View {
        let exams = plan.removedExams
        if !exams.isEmpty {
            Section("Mistakes from exams not in your plan") {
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
    private enum Editor: Identifiable {
        case new, change(ExamMistake)
        var id: String { if case .change(let mistake) = self { mistake.id } else { "new" } }
    }

    let plan: ExamPlanModel
    let examID: String
    @Environment(\.dismiss) private var dismiss
    @State private var editor: Editor?
    @State private var showsAllTopics = false
    @State private var confirmsDelete = false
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
                    Button("Log a missed question") { editor = .new }.buttonStyle(.primary).padding(.vertical, 4)
                }
            }
            if !entries.isEmpty {
                summary(mistakes.log.summary(of: examID))
                Section("Questions") {
                    ForEach(entries) { mistake in
                        Button { editor = .change(mistake) } label: { MistakeRow(mistakes: mistakes, mistake: mistake) }
                            .buttonStyle(.plain).accessibilityHint("Opens it to change or delete")
                            .swipeActions(allowsFullSwipe: false) { Button("Delete", role: .destructive) { mistakes.delete(mistake) } }
                    }
                }
            }
            if removed != nil {
                Section {
                    Button("Delete this log", role: .destructive) { confirmsDelete = true }
                        .confirmationDialog("Delete these logged mistakes?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button("Delete log", role: .destructive) { mistakes.deleteLog(of: examID) }
                        } message: { Text("This can’t be undone.") }
                }
            }
        }
        .navigationTitle("Mistakes").navigationBarTitleDisplayMode(.inline)
        // Nothing is left to show or add once a removed exam's last mistake is deleted.
        .onChange(of: exam == nil && entries.isEmpty) { _, isGone in if isGone { dismiss() } }
        .sheet(item: $editor) { editor in
            Group {
                switch editor {
                case .new: MistakeSheet(mistakes: mistakes, examID: examID, exam: exam)
                case .change(let mistake): MistakeSheet(mistakes: mistakes, examID: examID, exam: exam, changing: mistake)
                }
            }
            .preferredColorScheme(.light).tint(.evergreen)
        }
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
            if !mistake.note.isEmpty { Text(verbatim: mistake.note).font(.subheadline) }
        }
        .foregroundStyle(Color.ink).multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Logs one question after another, or changes one.
private struct MistakeSheet: View {
    let mistakes: MistakeLogModel
    let examID: String
    let exam: PracticeExam?
    var original: ExamMistake?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MistakeDraft
    /// The last question logged here, and how many so far.
    @State private var last: String?
    @State private var savedCount = 0
    @FocusState private var isWriting: Bool
    @State private var confirmsDiscard = false
    @State private var confirmsDelete = false

    init(mistakes: MistakeLogModel, examID: String, exam: PracticeExam?, changing original: ExamMistake? = nil) {
        (self.mistakes, self.examID, self.exam, self.original) = (mistakes, examID, exam, original)
        _draft = State(initialValue: original.map(MistakeDraft.init) ?? MistakeDraft())
    }

    private var hasUnsaved: Bool { original.map { MistakeDraft($0) != draft } ?? draft.hasContent }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                Form {
                    if let last {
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
                    choices("Section", ExamSection.allCases, \.title, $draft.section)
                    if let section = draft.section, section.hasTopics {
                        Section("Topic") {
                            NavigationLink {
                                TopicPicker(mistakes: mistakes, section: section, examID: examID, topicID: $draft.topicID)
                            } label: {
                                Text(verbatim: draft.topicID.map(mistakes.topicName) ?? "Choose a topic")
                                    .foregroundStyle(draft.topicID == nil ? Color.quiet : Color.ink).frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("mistake-topic")
                        }
                    }
                    choices("Why did you miss it?", MistakeReason.allCases, \.title, $draft.reason)
                    Section {
                        TextField("What to remember next time", text: $draft.note, axis: .vertical).lineLimit(2...5).focused($isWriting).accessibilityIdentifier("mistake-note")
                            .onChange(of: draft.note) { _, text in if text.count > MistakeLogModel.maximumNote { draft.note = String(text.prefix(MistakeLogModel.maximumNote)) } }
                    } header: { Text("Note, if you want one") } footer: {
                        Text("Use your own words and leave out the question itself. Exam questions are copyrighted.")
                    }
                    if let original {
                        Section {
                            Button("Delete", role: .destructive) { confirmsDelete = true }
                                .confirmationDialog("Delete this logged question?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                                    Button("Delete", role: .destructive) { if mistakes.delete(original) { dismiss() } }
                                }
                        }
                    }
                }
                .onChange(of: savedCount) { withAnimation { scroll.scrollTo("top", anchor: .top) } }
            }
            .navigationTitle(original == nil ? "Missed question" : "Change logged question").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(original == nil ? "Done" : "Cancel") { if hasUnsaved { confirmsDiscard = true } else { dismiss() } }
                        .confirmationDialog("Leave without saving?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button("Leave without saving", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { if original == nil { saveNew() } else if mistakes.save(draft, to: examID, on: exam, changing: original) { dismiss() } }
                        .disabled(!draft.isReady || !hasUnsaved)
                }
            }
        }
        .interactiveDismissDisabled(hasUnsaved)
    }

    /// Keeps the section, since missed questions are usually gone through in order.
    private func saveNew() {
        guard mistakes.save(draft, to: examID, on: exam), let saved = mistakes.log.mistakes.last else { return }
        let title = "\(mistakes.title(of: saved)) · \(saved.reason.title)"
        (last, savedCount, isWriting) = (title, savedCount + 1, false)
        AccessibilityNotification.Announcement("Logged \(title)").post()
        let section = draft.section
        draft = MistakeDraft()
        draft.section = section
    }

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

private struct TopicPicker: View {
    let mistakes: MistakeLogModel
    let section: ExamSection
    let examID: String
    @Binding var topicID: String?
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        let isSearching = !text.trimmingCharacters(in: .whitespaces).isEmpty
        let groups = isSearching ? mistakes.search(text, in: section) : mistakes.groups(in: section, examID: examID)
        List {
            if groups.isEmpty { Text("No topic matches. Try another word for it, or a broader one.").foregroundStyle(Color.quiet) }
            ForEach(groups) { group in
                Section(group.name) {
                    ForEach(group.topics) { topic in
                        Button { topicID = topic.id; dismiss() } label: { row(topic, showsPlace: isSearching || topic.parentID != nil) }
                            .buttonStyle(.plain).accessibilityAddTraits(topicID == topic.id ? .isSelected : [])
                    }
                }
            }
        }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search topics")
        .autocorrectionDisabled()
        .navigationTitle("Topic").navigationBarTitleDisplayMode(.inline)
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
