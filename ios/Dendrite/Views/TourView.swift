import DendriteCore
import SwiftUI
import UniformTypeIdentifiers

/// The tour, one step at a time, in place of the other screens. The buttons stay in view below the step.
struct TourView: View {
    let tour: TourModel
    let study: StudyModel
    let account: AppModel
    let exams: ExamPlanModel
    let sessions: PracticeModel
    @Environment(Navigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    /// Nothing is saved until the student says that the date is right.
    @State private var examDate: Date
    @Bindable var backup: BackupModel
    @State private var isChoosingBackup = false
    @AccessibilityFocusState private var isTitleFocused: Bool

    init(tour: TourModel, study: StudyModel, account: AppModel, exams: ExamPlanModel, sessions: PracticeModel, backup: BackupModel) {
        (self.tour, self.study, self.account, self.exams, self.sessions, self.backup) = (tour, study, account, exams, sessions, backup)
        _examDate = State(initialValue: study.preferences.examDate)
    }

    var body: some View {
        VStack(spacing: 0) {
            top
            Page {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(title).font(.display(38, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader).accessibilityFocused($isTitleFocused)
                        Text(text).font(.body)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    content
                }
                .frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
            }
            // Each step starts at its top.
            .id(tour.step.id)
            bottom
        }
        // The next step's buttons are where this one's were.
        .ignoresTapsAtFirst(tour.step.id)
        .keys(keys, shown: tour.step.id)
        .onChange(of: tour.step.id) { isTitleFocused = true }
        .onChange(of: study.preferences.examDay) { examDate = study.preferences.examDate }
        .fileImporter(isPresented: $isChoosingBackup, allowedContentTypes: [.data]) { result in Task { await backup.open(result) } }
        .sheet(item: $backup.pending) { RestoreSheet(pending: $0, model: backup).closesWithEscape().tint(.evergreen).preferredColorScheme(.light) }
    }

    // MARK: Around the step

    private var top: some View {
        HStack(spacing: 12) {
            Text("Step \(tour.number) of \(tour.tour.steps.count)").eyebrow()
            Spacer(minLength: 8)
            if !tour.isLast {
                Button("Skip tour") { tour.finish() }.buttonStyle(.quiet).accessibilityHint("You can open it again from Profile.")
            }
        }
        .clearOfWindowControls()
        .padding(.horizontal, 18).padding(.vertical, 8).frame(minHeight: 62)
        .overlay(alignment: .bottom) { Color.line.frame(height: 1) }
    }

    private var bottom: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { back; Spacer(minLength: 10); later; primary }
            VStack(spacing: 8) { primary; later; back }
        }
        // Large text gets the full width, so the buttons stay in one row and leave room for the step.
        .padding(.horizontal, 18).padding(.vertical, 10).frame(maxWidth: type.isAccessibilitySize ? .infinity : 760).frame(maxWidth: .infinity)
        .background(Color.paper).overlay(alignment: .top) { Color.line.frame(height: 1) }
    }

    @ViewBuilder private var back: some View {
        if tour.number > 1 { Button("Back") { tour.back() }.buttonStyle(.quiet) }
    }

    @ViewBuilder private var later: some View {
        if tour.step.content == .examDate { Button("Not now") { tour.next() }.buttonStyle(.quiet).accessibilityHint("Leaves the date as it is.") }
    }

    private var primary: some View {
        Button(primaryTitle) {
            if tour.step.content == .examDate, !saveExamDay() { return }
            goOn()
        }
        .buttonStyle(.primary)
    }

    private func goOn() { if tour.isLast { tour.finish() } else { tour.next() } }

    private var keys: [KeyAction] {
        // Not for the date: pressing Return twice would confirm one she hasn't read.
        (tour.step.content == .examDate ? [] : KeyAction.go(primaryTitle, space: false, goOn))
            + (tour.number > 1 ? [KeyAction(title: "Back", key: "[", modifiers: .command) { tour.back() }] : [])
            + (tour.isLast ? [] : [KeyAction(title: "Skip tour", key: ".", modifiers: .command) { tour.finish() }])
    }

    private var primaryTitle: String {
        if tour.step.content == .examDate { return chosenDay == exams.mcatDay ? "Yes, that’s right" : "Save this date" }
        return tour.isLast ? "Done" : tour.number == 1 ? "Start" : "Next"
    }

    // MARK: The steps

    private var title: String {
        guard tour.step.content == .welcome else { return tour.step.title }
        return switch tour.opening {
        case .new: "Welcome to Dendrite"
        case .updated: "A short tour of Dendrite"
        case .restored: "Your backup is restored"
        }
    }

    private var text: String {
        tour.step.content == .welcome ? tour.welcome(account.connection) : tour.step.text
    }

    @ViewBuilder private var content: some View {
        switch tour.step.content {
        case .welcome:
            if tour.opening == .new { restore }
            if width != .compact, !type.isAccessibilitySize { HeroArt().frame(height: 260).background(Color.sage).clipShape(.rect(cornerRadius: 24)) }
        case .examDate: date
        case .practiceExams: practiceExams
        case .tutor:
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Name").font(.body.weight(.semibold)).accessibilityHidden(true)
                    TutorNameField(study: study).padding(.horizontal, 15).frame(minHeight: 50)
                        .background(.white, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.line) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Teaching style").font(.body.weight(.semibold)).accessibilityHidden(true)
                    TeachingStylePicker(study: study).labelsHidden().frame(minHeight: 44)
                }
            }
            .card()
        case .connection:
            VStack(alignment: .leading, spacing: 16) {
                ConnectionControls(account: account).buttonStyle(.quiet)
                Text(ConnectionControls.note).font(.subheadline).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            }
            .card()
        case .features(let features):
            RowStack(items: features.filter { $0.place != .practice || sessions.hasQuestions }) { feature in
                if let place = feature.place {
                    LinkRow(title: feature.title, detail: feature.text, icon: feature.icon, color: .sage) { open(place, navigation) }
                } else {
                    HStack(spacing: 15) {
                        IconTile(icon: feature.icon, color: .apricot)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(feature.title).font(.body.weight(.semibold))
                            Text(feature.text).font(.subheadline).foregroundStyle(Color.quiet)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10).accessibilityElement(children: .combine)
                }
            }
            .card()
        }
    }

    /// Before anything is set, so nothing has to be set twice.
    private var restore: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Used Dendrite before?").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("Restore your backup first. It brings back your history and settings, so you don’t set them twice.").foregroundStyle(Color.quiet)
            Button("I have a backup to restore") { isChoosingBackup = true }.buttonStyle(.quiet).disabled(backup.work != nil)
            if let work = backup.work { HStack(spacing: 12) { ProgressView(); Text(work.rawValue) } }
            if let notice = backup.notice { Label(notice, systemImage: "info.circle").foregroundStyle(Color.sideChain) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    private var chosenDay: LocalDay { LocalDay(containing: examDate, in: .current) }

    /// On a new install the date is only the one Dendrite starts with.
    private var isOwnDate: Bool { tour.opening != .new || !study.asksForExamDay }

    private var date: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let day = exams.mcatDay { Text("\(isOwnDate ? "The saved date is" : "Dendrite is set to") \(day.noon.formatted(.dateTime.weekday(.wide).month(.wide).day().year())). Is that right?").font(.body.weight(.semibold)) }
            DatePicker("MCAT date", selection: $examDate, displayedComponents: .date).labelsHidden()
                // The button doesn’t wrap, so at the largest sizes it would be wider than a narrow window. The line above has the full size.
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            Text("You can change it later in Profile.").foregroundStyle(Color.quiet)
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    private func saveExamDay() -> Bool {
        exams.moveMCAT(to: chosenDay)
        guard exams.saveFailed else { return true }
        // The app's own alert tells her here, since no exam sheet is open.
        (exams.saveFailed, study.saveFailed) = (false, true)
        return false
    }

    private var practiceExams: some View {
        VStack(alignment: .leading, spacing: 14) {
            if exams.isUnreadable {
                Text("Your saved exams can’t be read right now. Nothing was changed.")
            } else if exams.exams.isEmpty {
                Text("None added yet.").foregroundStyle(Color.quiet)
            }
            ForEach(exams.exams) { exam in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: exam.name).font(.body.weight(.semibold))
                    Text(exam.day.withWeekday).font(.subheadline).foregroundStyle(Color.quiet)
                }
                .accessibilityElement(children: .combine)
            }
            Button(exams.isUnreadable ? "Open practice exams" : exams.exams.isEmpty ? "Add practice exams" : "Add or change exams") {
                navigation.sheet = exams.isUnreadable || !exams.exams.isEmpty ? .exams : .addExams
            }
            .buttonStyle(.quiet)
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    func open(_ place: TourFeature.Place, _ navigation: Navigation) {
        switch place {
        case .tab(let tab): navigation.destination = tab
        case .practice:
            sessions.closeReport()
            // From the first page each time, so that Back never leads to a second copy.
            navigation.destination = .today
            navigation.openPractice()
        case .exams:
            tour.noteOpened()
            navigation.sheet = .exams
            return
        case .share:
            tour.noteOpened()
            navigation.sheet = .share
            return
        }
        // Also when that tab was open already.
        tour.stepAside()
    }
}

/// The way back to the tour, above the screen that was opened from it.
struct TourBar: View {
    let tour: TourModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { Text("You’re on the tour").font(.callout); Spacer(minLength: 8); end; back }
            HStack(spacing: 10) { end; back }
            VStack(spacing: 6) { back; end }
        }
        .clearOfWindowControls()
        .padding(.horizontal, 18).padding(.vertical, 5).frame(maxWidth: .infinity)
        .background(Color.apricot)
    }

    private var back: some View { Button("Back to the tour") { tour.comeBack() }.buttonStyle(.quiet).fixedSize() }
    private var end: some View { Button("End tour") { tour.finish() }.buttonStyle(.quiet).fixedSize() }
}
