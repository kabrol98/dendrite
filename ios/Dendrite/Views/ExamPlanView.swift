import DendriteCore
import SwiftUI

/// Every exam by date, with the next one's goals. This is the app's own calendar and never touches the iPad's.
struct ExamPlanSheet: View {
    @Bindable var plan: ExamPlanModel
    let navigation: Navigation
    enum Page: Hashable { case add, exam(String), mistakes(String) }
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Page]
    @State private var confirmsNewPlan = false

    /// `path` is the page to open on, with the list of exams behind it.
    init(plan: ExamPlanModel, navigation: Navigation, path: [Page] = []) {
        (self.plan, self.navigation) = (plan, navigation)
        _path = State(initialValue: path)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                if plan.isUnreadable { unreadable } else { exams }
                RemovedExamLogs(plan: plan)
            }
            .navigationTitle("Practice exams").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .add:
                    // The tour opens this page directly, so it needs its own way out.
                    AddExams(plan: plan).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                case .exam(let id): ExamDetail(plan: plan, id: id, open: open)
                case .mistakes(let id):
                    // So does this one, from Today.
                    MistakesPage(plan: plan, examID: id).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                }
            }
        }
        .alert("That could not be saved", isPresented: $plan.saveFailed) {} message: {
            Text("Anything you typed is still here. Check that the iPad has free storage, then try again.")
        }
        .onAppear {
            plan.saveFailed = false
            plan.refresh()
        }
    }

    private var unreadable: some View {
        Section {
            Text("Your exam plan can’t be read. It may come from a newer version of Dendrite, so check TestFlight for an update. Nothing was changed.")
            Button("Start a new plan", role: .destructive) { confirmsNewPlan = true }
                .confirmationDialog("Replace the plan that can’t be read?", isPresented: $confirmsNewPlan, titleVisibility: .visible) {
                    Button("Start a new plan", role: .destructive) { plan.startNewPlan() }
                } message: { Text("This deletes the saved exams and goals\(plan.mistakes.hasNewDraft ? ", and any missed question you started" : ""). Your study history, logged mistakes and scores stay.") }
        }
    }

    @ViewBuilder private var exams: some View {
        if let next = plan.next {
            Section("Next exam") { row(next) }
            GoalSection(plan: plan, exam: next, open: open)
        }
        Section {
            if plan.exams.isEmpty {
                Text("Add the days of your practice exams. Before each one you’ll get up to three small goals from your own practice.").foregroundStyle(Color.quiet)
            }
            NavigationLink(value: Page.add) { Label("Add practice exams", systemImage: "plus").frame(minHeight: 44) }
        }
        if !plan.later.isEmpty { Section("Later") { ForEach(plan.later) { row($0) } } }
        Section("MCAT") {
            DatePicker("MCAT date", selection: Binding(get: { (plan.mcatDay ?? plan.today).noon }, set: { plan.moveMCAT(to: LocalDay(containing: $0, in: .current)) }),
                       displayedComponents: .date)
            if let day = plan.mcatDay, let countdown = plan.countdown(to: day) { Text(countdown).foregroundStyle(Color.quiet) }
        }
        if !plan.past.isEmpty { Section("Past") { ForEach(plan.past) { row($0) } } }
    }

    private func row(_ exam: PracticeExam) -> some View {
        NavigationLink(value: Page.exam(exam.id)) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: exam.name).font(.body.weight(.semibold))
                Text([exam.day.withWeekday, plan.countdown(to: exam.day), plan.mistakes.countText(exam.id), plan.scores.result(exam.id).map { _ in "Scores entered" }].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Color.quiet)
                Notices(plan.notices(for: exam.day, except: exam.id))
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }

    private func open(_ step: ExamPlanModel.GoalStep) {
        dismiss()
        step.run(navigation)
    }
}

/// Stays open after each exam, with the next day and name filled in.
private struct AddExams: View {
    let plan: ExamPlanModel
    @State private var name = ""
    @State private var day: LocalDay
    @State private var added: [String] = []

    init(plan: ExamPlanModel) {
        self.plan = plan
        _name = State(initialValue: plan.suggestedName)
        _day = State(initialValue: plan.suggestedDay)
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name).submitLabel(.done).accessibilityIdentifier("exam-name")
                    .onChange(of: name) { _, text in if text.count > ExamPlanModel.maximumName { name = String(text.prefix(ExamPlanModel.maximumName)) } }
                DatePicker("Day", selection: Binding(get: { day.noon }, set: { day = LocalDay(containing: $0, in: .current) }), displayedComponents: .date)
                if let last = plan.exams.last?.day {
                    Flow {
                        ForEach([1, 2], id: \.self) { weeks in
                            let date = last.adding(days: 7 * weeks)
                            Button("\(weeks) week\(weeks == 1 ? "" : "s") later, \(date.friendly)") { day = date }
                                .buttonStyle(.quiet(selected: day == date)).accessibilityAddTraits(day == date ? .isSelected : [])
                        }
                    }
                }
                Notices(plan.notices(for: day) + (day < plan.today ? ["This day has passed, so it will be listed under Past."] : []))
                Button("Add exam, \(day.withWeekday)", action: add).buttonStyle(.primary)
            } footer: { Text("The next day and name fill in for you. Change them if they’re different.") }
            let shown = added.compactMap(plan.exam)
            if !shown.isEmpty {
                Section("Added just now") {
                    ForEach(shown) { exam in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: exam.name).font(.body.weight(.semibold))
                                Text(exam.day.withWeekday).font(.subheadline).foregroundStyle(Color.quiet)
                            }
                            .accessibilityElement(children: .combine)
                            Spacer()
                            Button("Remove") { remove(exam) }.buttonStyle(.quiet).accessibilityLabel("Remove \(exam.name)")
                        }
                    }
                }
            }
        }
        // The next exam's button moves under the finger, and "Add exam" is ready for another one.
        .ignoresTapsAtFirst(plan.exams.map(\.id))
        .navigationTitle("Add practice exams").navigationBarTitleDisplayMode(.inline)
    }

    /// The suggested name and day follow, unless they were changed.
    private func remove(_ exam: PracticeExam) {
        let isSuggested = (name, day) == (plan.suggestedName, plan.suggestedDay)
        guard plan.delete(exam.id), isSuggested else { return }
        (name, day) = (plan.suggestedName, plan.suggestedDay)
    }

    private func add() {
        guard plan.add(name, on: day), let exam = plan.plan.exams.last else { return }
        added.insert(exam.id, at: 0)
        AccessibilityNotification.Announcement("Added \(exam.name), \(exam.day.withWeekday)").post()
        (name, day) = (plan.suggestedName, plan.suggestedDay)
    }
}

private struct ExamDetail: View {
    let plan: ExamPlanModel
    let id: String
    let open: (ExamPlanModel.GoalStep) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editor: ExamEditor
    @State private var confirmsDelete = false

    init(plan: ExamPlanModel, id: String, open: @escaping (ExamPlanModel.GoalStep) -> Void) {
        (self.plan, self.id, self.open) = (plan, id, open)
        _editor = State(initialValue: ExamEditor(plan, id: id))
    }

    var body: some View {
        Form {
            if let exam = plan.exam(id) {
                Section {
                    TextField("Name", text: $editor.name).submitLabel(.done).accessibilityIdentifier("exam-name")
                    DatePicker("Day", selection: Binding(get: { editor.day.noon }, set: { editor.day = LocalDay(containing: $0, in: .current) }), displayedComponents: .date)
                    LabeledContent(editor.day.weekday, value: plan.countdown(to: editor.day) ?? "Past")
                    Notices(plan.notices(for: editor.day, except: id))
                    if !editor.isSaved { Button("Not saved yet. Try again") { editor.save() }.frame(minHeight: 44) }
                }
                ScoreSection(plan: plan, exam: exam)
                MistakeSection(plan: plan, exam: exam)
                GoalSection(plan: plan, exam: exam, open: open)
                Section {
                    Button("Delete exam", role: .destructive) { confirmsDelete = true }
                        .confirmationDialog("Delete \(exam.name)?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button("Delete exam", role: .destructive) { if plan.delete(id) { dismiss() } }
                        } message: { Text((plan.scores.result(id) == nil ? "Its goals are deleted too." : "The scores you entered for it are deleted too, and so are its goals. This can’t be undone.") + " Your answers stay in your history."
                            + (plan.scores.isUnreadable ? " Your saved scores can’t be read, so they are left as they are." : "")
                            + (plan.mistakes.draft(for: id) == nil ? "" : " The missed question you started is deleted.")
                            + (plan.mistakes.count(id) > 0 || plan.mistakes.isUnreadable ? " The mistakes you logged are kept, and stay listed under Practice exams." : "")) }
                }
            }
        }
        // The next goal's button moves under the finger, and a deleted goal has no Undo.
        .ignoresTapsAtFirst(plan.exam(id)?.activeGoals.map(\.id))
        .navigationTitle("Practice exam").navigationBarTitleDisplayMode(.inline)
        // One more try before what was entered goes with the page.
        .onDisappear { if !editor.isSaved { editor.save() } }
    }
}

/// An exam's goals. A past exam shows only what was done.
private struct GoalSection: View {
    let plan: ExamPlanModel
    let exam: PracticeExam
    let open: (ExamPlanModel.GoalStep) -> Void
    @State private var newGoal = ""

    private var isPast: Bool { exam.day < plan.today }
    private var isNext: Bool { plan.next?.id == exam.id }
    private var goals: [PrepGoal] { exam.activeGoals.filter { !isPast || plan.progress(of: $0, in: exam).isDone } }

    var body: some View {
        if !isPast || !goals.isEmpty {
            Section {
                ForEach(goals) { goal in
                    if isPast {
                        HStack(alignment: .firstTextBaseline, spacing: 12) { GoalMark(isDone: true); Text(verbatim: goal.title) }.accessibilityElement(children: .combine)
                    } else if goal.check != nil {
                        suggested(goal)
                    } else {
                        OwnGoal(plan: plan, exam: exam, goal: goal)
                    }
                }
                if !isPast {
                    ViewThatFits(in: .horizontal) {
                        HStack { field.frame(minWidth: 220); addButton }
                        VStack(alignment: .leading) { field; addButton }
                    }
                    if exam.goals.contains(where: \.isDismissed) {
                        Button("Bring back dismissed goals") { plan.bringBackGoals(in: exam.id) }.frame(minHeight: 44)
                    }
                }
            } header: { Text(isPast ? "Goals done" : "Goals before this exam") } footer: { if !isPast { Text(footer) } }
        }
    }

    private var field: some View {
        TextField("Add your own goal", text: $newGoal).submitLabel(.done).onSubmit(add).accessibilityIdentifier("new-goal")
            .onChange(of: newGoal) { _, text in if text.count > ExamPlanModel.maximumGoal { newGoal = String(text.prefix(ExamPlanModel.maximumGoal)) } }
    }
    private var addButton: some View {
        Button("Add goal", action: add).buttonStyle(.quiet).disabled(newGoal.trimmingCharacters(in: .whitespaces).isEmpty)
    }
    private func add() {
        if plan.addGoal(newGoal, to: exam.id) { newGoal = "" }
    }

    private var footer: String {
        if exam.hasSuggestions {
            return "Suggested goals come from your saved answers and check themselves off as you practice. Shown answers don’t count. Hints count only for finishing a lesson."
        }
        if !isNext, let earlier = plan.examJustBefore(exam) { return "No goals are suggested for this exam, because it is so soon after \(earlier.name)." }
        guard isNext, exam.day.days(since: plan.today) <= ExamPlanModel.goalWindow else {
            return "Suggested goals appear when this is your next exam and it is \(ExamPlanModel.goalWindow) days away or less."
        }
        if exam.day == plan.today { return "No goals are suggested on the day of an exam." }
        guard plan.isRestDay else { return "Nothing to suggest from your saved answers right now." }
        return "No goals are suggested on the day after an exam, so you can go over it."
            + (exam.day.days(since: plan.today) > 1 ? " They can appear tomorrow." : "")
    }

    private func suggested(_ goal: PrepGoal) -> some View {
        let progress = plan.progress(of: goal, in: exam), step = plan.step(for: goal, in: exam)
        return HStack(alignment: .top, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                GoalMark(isDone: progress.isDone).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: goal.title).font(.body.weight(.semibold))
                        Text(verbatim: goal.why).font(.subheadline).foregroundStyle(Color.quiet)
                        if !progress.isClosed, progress.isDone || !progress.isUnreadable { Text(status(progress)).font(.subheadline.weight(.medium)) }
                        if let note = step.note { Text(verbatim: note).font(.subheadline) }
                    }
                    // Without this the largest text is cut to one line.
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    if let title = step.title {
                        Button(title) { open(step) }.buttonStyle(.quiet).accessibilityLabel("\(title): \(goal.title)")
                    }
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            RowButton("Dismiss goal: \(goal.title)", icon: "xmark") { plan.dismissGoal(goal.id, in: exam.id) }
        }
        .foregroundStyle(Color.ink).padding(.vertical, 4)
    }

    private func status(_ progress: StudyModel.GoalProgress) -> String {
        if progress.isDone { return (1..<progress.needed).contains(progress.done) ? "Done, with \(progress.done) of \(progress.needed)" : "Done" }
        return "\(progress.done) of \(progress.needed) so far"
    }
}

/// Ticked and reworded in place.
private struct OwnGoal: View {
    let plan: ExamPlanModel
    let exam: PracticeExam
    let goal: PrepGoal
    @State private var title = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { plan.toggleGoal(goal.id, in: exam.id) } label: { GoalMark(isDone: goal.isTicked).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
                .buttonStyle(.plain).hoverEffect().padding(.leading, -11)
                .accessibilityLabel(goal.title).accessibilityValue(goal.isTicked ? "Done" : "Not done")
            TextField("Goal", text: $title, axis: .vertical).focused($isEditing).accessibilityLabel("Edit goal")
                .onChange(of: title) { _, text in
                    if text.count > ExamPlanModel.maximumGoal { title = String(text.prefix(ExamPlanModel.maximumGoal)) }
                    plan.renameGoal(goal.id, in: exam.id, title)
                }
                // A blank goal goes back to its last text.
                .onChange(of: isEditing) { _, editing in if !editing, plan.renameGoal(goal.id, in: exam.id, title) { title = plan.exam(exam.id)?.goals.first { $0.id == goal.id }?.title ?? goal.title } }
            RowButton("Delete goal: \(goal.title)", icon: "trash") { plan.deleteGoal(goal.id, in: exam.id) }
        }
        .foregroundStyle(Color.ink)
        .onAppear { title = goal.title }
    }
}

private struct GoalMark: View {
    let isDone: Bool
    var body: some View {
        Image(systemName: isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(isDone ? Color.ring : Color.quiet)
            .accessibilityLabel(isDone ? "Done" : "Not done")
    }
}

private struct RowButton: View {
    let label: String
    let icon: String
    let action: () -> Void
    init(_ label: String, icon: String, action: @escaping () -> Void) { (self.label, self.icon, self.action) = (label, icon, action) }
    var body: some View {
        Button(action: action) { Image(systemName: icon).font(.footnote.weight(.semibold)).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
            .buttonStyle(.plain).hoverEffect().accessibilityLabel(label)
    }
}

/// Points something out without stopping anything.
private struct Notices: View {
    let notices: [String]
    init(_ notices: [String]) { self.notices = notices }
    var body: some View {
        ForEach(notices, id: \.self) { notice in
            HStack(alignment: .firstTextBaseline, spacing: 8) { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true); Text(notice) }
                .font(.subheadline).foregroundStyle(Color.ink)
        }
    }
}

/// The next exam on Today.
struct NextExamCard: View {
    let plan: ExamPlanModel
    @Environment(Navigation.self) private var navigation

    var body: some View {
        Button { navigation.sheet = .exams } label: {
            HStack(spacing: 15) {
                Image(systemName: "calendar").font(.title3).frame(width: 48, height: 48).background(Color.apricot, in: .rect(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).font(.body.weight(.semibold))
                    Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            .multilineTextAlignment(.leading).card().contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(.plain).hoverEffect().accessibilityHint("Opens your exam plan")
    }

    private var title: String {
        if plan.isUnreadable { return "Practice exams" }
        return plan.next?.name ?? (plan.past.isEmpty ? "Plan your practice exams" : "No practice exam ahead")
    }

    private var detail: String {
        if plan.isUnreadable { return "Your plan can’t be read. Open it to see why." }
        guard let next = plan.next else { return plan.past.isEmpty ? "Add the days once and get a few small goals before each." : "Add the next one when you know the day." }
        let (done, total) = plan.goalCount(next)
        return [plan.countdown(to: next.day), total == 0 ? nil : "\(done) of \(total) goal\(total == 1 ? "" : "s") done"].compactMap { $0 }.joined(separator: " · ")
    }
}

extension LocalDay {
    /// Noon here on this day, for date pickers.
    var noon: Date {
        let parts = description.split(separator: "-").compactMap { Int($0) }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .now
    }
    /// "Saturday"
    var weekday: String { noon.formatted(.dateTime.weekday(.wide)) }
    /// "Saturday, January 2"
    var withWeekday: String { noon.formatted(.dateTime.weekday(.wide).month(.wide).day()) }
}
