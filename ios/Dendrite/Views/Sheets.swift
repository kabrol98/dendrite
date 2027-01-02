import DendriteCore
import SwiftUI

struct LogLessonSheet: View {
    let study: StudyModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var date = Date.now
    static let maximumTitle = 65

    var body: some View {
        NavigationStack {
            Form {
                Section("What did you cover?") {
                    TextField("Lesson title", text: $title).submitLabel(.done).onSubmit(save)
                        .onChange(of: title) { _, text in if text.count > Self.maximumTitle { title = String(text.prefix(Self.maximumTitle)) } }
                        .accessibilityIdentifier("lesson-title")
                    DatePicker("Studied on", selection: $date, in: ...Date.now, displayedComponents: .date)
                }
                if !study.suggestedTopics.isEmpty {
                    Section("Or choose a topic") {
                        ForEach(study.suggestedTopics, id: \.id) { topic in
                            Button { title = study.title(of: topic.id) } label: {
                                HStack {
                                    Text(verbatim: study.title(of: topic.id)).foregroundStyle(Color.ink)
                                    Spacer()
                                    if title == study.title(of: topic.id) { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("I just studied…").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Log topic", action: save).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
    }

    private func save() {
        // Today keeps the exact time. Another day has no known time, so it uses noon.
        let calendar = Calendar.current
        let day = calendar.isDateInToday(date) ? nil : calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date)
        if study.logLesson(title, on: day) { dismiss() }
    }
}

/// Everything `StudyModel.eraseEverything` removes, by the tables that hold it. A test checks that no table is left out.
enum EraseWarning {
    static let contents: [(name: String, tables: Set<String>)] = [
        ("lessons and topics", ["topics", "edges"]),
        ("answers and drawings", ["study_events", "attempts", "review_cards"]),
        ("study sessions, passages, timed sections and added questions", ["bank_sessions", "bank_uses", "bank_questions", "passage_sessions", "passage_uses", "passage_marks"]),
        ("fact card reviews", ["fact_reviews"]),
        ("anything you hid or skipped", ["bank_flags", "passage_flags", "fact_marks"]),
        ("logged exam mistakes", ["mistake_exams", "mistake_entries"]),
        ("conversations", ["messages"]),
        // The exam plan with its goals and the scores are settings too.
        ("practice exams, their scores and reports, goals, drafts and settings", ["settings"]),
    ]
    static var text: String {
        "Save a backup first if you might want this back. Erasing can’t be undone. It removes from this iPad your \(contents.map(\.name).joined(separator: ", ")). “Add new questions automatically” turns off. ChatGPT stays connected."
    }
}

struct ProfileSheet: View {
    let study: StudyModel
    let account: AppModel
    let topUps: TopUpModel
    /// Missing where Profile opens over a question, so the tour can't interrupt it.
    let tour: TourModel?
    /// Missing there too.
    let news: WhatsNewList?
    /// Missing there too.
    let share: (() -> ProgressShare)?
    /// Missing there too. The chat on a question has its own button for it.
    let gaps: GapModel?
    @Environment(\.dismiss) private var dismiss
    @State private var examDate: Date
    @State private var confirmsErase = false
    @State private var opensBackup = false
    @State private var confirmsForget = false
    /// Counts the copies, so tapping again confirms again.
    @State private var logCopies = 0
    @State private var showsCopied = false

    init(study: StudyModel, account: AppModel, topUps: TopUpModel, tour: TourModel? = nil, news: WhatsNewList? = nil, share: (() -> ProgressShare)? = nil, gaps: GapModel? = nil) {
        self.study = study
        self.account = account
        self.topUps = topUps
        self.tour = tour
        self.news = news
        self.share = share
        self.gaps = gaps
        _examDate = State(initialValue: study.preferences.examDate)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TutorNameField(study: study)
                    TeachingStylePicker(study: study)
                    DatePicker("MCAT date", selection: $examDate, displayedComponents: .date)
                        .onChange(of: examDate) { _, date in
                            study.setExamDay(LocalDay(containing: date, in: .current))
                        }
                } header: { Text("Your tutor") } footer: { Text("Style changes tone only. Scoring and history stay the same.") }
                StudentNameSection(study: study)
                connection
                TopUpSection(model: topUps)
                Section {
                    if let tour {
                        Button("Show the tour") {
                            tour.replay()
                            dismiss()
                        }
                    }
                    if let news { NavigationLink("What’s new") { news } }
                    if let share { NavigationLink("Share your progress") { ShareProgressView(model: share()) } }
                    NavigationLink("Back up and restore") { BackupView(study: study) }
                    copyLog
                    Button("Erase all study data", role: .destructive) { confirmsErase = true }
                        .confirmationDialog("Erase all study data?", isPresented: $confirmsErase, titleVisibility: .visible) {
                            Button("Save a backup first") { opensBackup = true }
                            Button("Erase everything", role: .destructive) { study.eraseEverything() }
                        } message: { Text(EraseWarning.text) }
                } header: { Text("Help and data") } footer: {
                    Text("Dendrite \(AppInfo.version). Study data stays on this iPad and in its backups, except what you send to ChatGPT, share yourself or back up somewhere else. The log holds no messages, names or sign-in codes. Deleting the app erases your history, so save a backup first.")
                }
            }
            // Disconnecting puts the sign-in button where Disconnect was.
            .ignoresTapsAtFirst(account.connection)
            .navigationTitle("Profile").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $opensBackup) { BackupView(study: study) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private var copyLog: some View {
        Button {
            UIPasteboard.general.string = account.logForCopying
            logCopies += 1
            AccessibilityNotification.Announcement("Diagnostic log copied").post()
        } label: {
            HStack {
                Text("Copy diagnostic log")
                Spacer(minLength: 8)
                if showsCopied { Label("Copied", systemImage: "checkmark.circle.fill").foregroundStyle(Color.ring) }
            }
        }
        .task(id: logCopies) {
            guard logCopies > 0 else { return }
            showsCopied = true
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { showsCopied = false }
        }
    }

    private var isIdle: Bool { account.activity == nil }

    private var connection: some View {
        Section {
            ConnectionControls(account: account)
            switch account.connection {
            case .signedOut(let registered):
                if registered {
                    Button("Reset saved registration", role: .destructive) { confirmsForget = true }.disabled(!isIdle)
                        .confirmationDialog("Register again next time?", isPresented: $confirmsForget, titleVisibility: .visible) {
                            Button("Reset registration", role: .destructive) { account.forgetRegistration() }
                        } message: { Text("Use this only if connecting keeps failing.") }
                }
            case .signedIn, .unreadable:
                if let gaps, account.connection == .signedIn(plan: true) {
                    NavigationLink { TutorSharingPage(gaps: gaps, isDemo: account.mode == .mock) } label: { LabeledContent("What your tutor gets", value: gaps.sharing.isOn ? "On" : "Off") }
                }
                Button("Disconnect", role: .destructive) { account.disconnect() }.disabled(!isIdle)
            }
        } header: { Text(account.mode == .mock ? "Connection (demo)" : "Connection") } footer: {
            Text(ConnectionControls.note + " Your notes and what you missed go to your tutor only after you agree under “What your tutor gets”. You can turn that off there. What a chat sends is also listed under its text field.")
        }
    }
}

struct TutorNameField: View {
    let study: StudyModel
    @State private var name: String

    init(study: StudyModel) {
        self.study = study
        _name = State(initialValue: study.preferences.tutorName)
    }

    var body: some View {
        TextField("Tutor name", text: $name).submitLabel(.done)
            .onChange(of: name) { _, text in
                if text.count > Preferences.maximumNameLength { name = String(text.prefix(Preferences.maximumNameLength)) }
                study.update { $0.rename(name) }
            }
    }
}

struct TeachingStylePicker: View {
    let study: StudyModel
    var body: some View {
        Picker("Teaching style", selection: Binding(get: { study.preferences.style }, set: { style in study.update { $0.style = style } })) {
            ForEach(TeachingStyle.allCases) { Text($0.title).tag($0) }
        }
    }
}

/// Whether ChatGPT is connected, and the button to connect it. Nothing starts without a tap.
struct ConnectionControls: View {
    static let note = "Questions to your tutor and checks of a drawing use your ChatGPT plan and its limits. A check sends only that drawing and its card. Dendrite never turns on paid use. Dendrite is not made or endorsed by OpenAI."
    let account: AppModel

    var body: some View {
        LabeledContent("ChatGPT", value: status)
        if let activity = account.activity {
            HStack {
                ProgressView()
                Text(activity.rawValue)
                Spacer()
                if activity == .signIn { Button("Cancel") { account.cancel() } }
            }
        }
        if !account.notice.isEmpty { Text(account.notice).foregroundStyle(Color.quiet) }
        if let connect { Button(connect) { account.signIn() }.disabled(account.activity != nil) }
    }

    private var connect: String? {
        switch account.connection {
        case .signedOut: "Continue with ChatGPT"
        case .signedIn(let plan): plan ? nil : "Allow plan use"
        case .unreadable: "Connect again"
        }
    }

    private var status: String {
        switch account.connection {
        case .signedOut: "Not connected"
        case .signedIn(plan: true): "Connected"
        case .signedIn(plan: false): "Connected, without plan use"
        case .unreadable: "Couldn’t be read"
        }
    }
}
