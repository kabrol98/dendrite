import Charts
import DendriteCore
import SwiftUI

// MARK: Progress

/// Each exam's scores, and how each section moved. It states numbers, without a target or a judgment.
struct PracticeExamsCard: View {
    let plan: ExamPlanModel
    let strengths: TopicStrengthModel
    let sessions: PracticeModel
    let timed: TimedSectionModel
    @Environment(Navigation.self) private var navigation
    @Environment(\.dynamicTypeSize) private var type
    @State private var width = 0.0
    @State private var showsAll = false
    @State private var topics: ExamSection?
    @State private var confirmsNew = false
    @State private var startFailed = false
    /// The sections with questions left for a timed one. Nil until they are counted.
    @State private var timeable: Set<ExamSection>?
    private static let limit = 3

    private var scores: ExamScores { plan.scores.scores }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Practice exams").font(.display(25)).accessibilityAddTraits(.isHeader)
            if plan.scores.isUnreadable { unreadable } else {
                if scores.results.isEmpty {
                    Text("After a practice exam, enter your scores or import your course’s score report to see them here. They stay on this iPad and in its backups.").foregroundStyle(Color.quiet)
                } else {
                    charts
                    if let text = scores.lowestText, let lowest = scores.lowest { lowestNote(text, lowest) }
                    list
                }
                ReportsSection(plan: plan)
                Flow {
                    if let exam = plan.examToScore {
                        Button(plan.unfinishedScores(exam) ?? "Add scores from \(exam.name)", systemImage: plan.unfinishedScores(exam) == nil ? "plus" : "square.and.pencil") { navigation.sheet = .examScores(exam.id) }
                    }
                    ImportReportButton(plan: plan)
                    Button("All practice exams", systemImage: "calendar") { navigation.sheet = .exams }
                }
                .buttonStyle(.quiet)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        .card()
        .accessibilityElement(children: .contain).accessibilityIdentifier("practice-exams")
        .task(id: scores.lowestText) { countTimed() }
        .sheet(item: $topics) { SectionTopicsSheet(model: strengths, section: $0).closesWithEscape().preferredColorScheme(.light).tint(.evergreen) }
        .alert("That could not be saved", isPresented: $startFailed) {} message: { Text("Nothing changed. Check that the iPad has free storage, then try again.") }
    }

    private var isBusy: Bool { sessions.session.map { $0.ended == nil } ?? false }

    /// A section without enough unused questions gets no button, since its page could only say so.
    private func countTimed() {
        guard scores.lowestText != nil, timed.isOffered, !isBusy else { return }
        timeable = timed.sectionsLeft()
    }

    @ViewBuilder private var unreadable: some View {
        Text(ScoreSection.unreadable)
        Button("Start over with scores", role: .destructive) { confirmsNew = true }.buttonStyle(.quiet)
            .confirmationDialog("Delete the scores that can’t be read?", isPresented: $confirmsNew, titleVisibility: .visible) {
                Button("Delete them and start over", role: .destructive) { startFailed = !plan.scores.startOver() }
            } message: { Text("This can’t be undone. Your exams, goals, logged mistakes and study history stay.") }
    }

    private var charts: some View {
        let count = type.isAccessibilitySize ? 1 : width >= 860 ? 4 : width >= 420 ? 2 : 1
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: count), spacing: 14) {
            ForEach(ExamSection.allCases, id: \.self) { SectionTile(section: $0, scores: scores) }
        }
    }

    private func lowestNote(_ text: String, _ lowest: ExamScores.Lowest) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text).font(.body.weight(.semibold))
            // With all of them equal there is none to point to.
            if !lowest.isAll {
                ForEach(lowest.sections, id: \.self) { section in
                    if section.hasTopics {
                        let count = strengths.toWorkOn(in: section).count
                        if count == 0 { Text("No \(section.title) topic stands out as one to work on yet.").foregroundStyle(Color.quiet) }
                        Flow {
                            if count > 0 { Button("\(count) \(section.title) \(count == 1 ? "topic" : "topics") to work on", systemImage: "list.bullet") { topics = section } }
                            if timed.isOffered, timeable?.contains(section) ?? true {
                                Button("Timed \(section.title) section", systemImage: "timer") {
                                    timed.closeResults()
                                    // Counts what is left first, since the length depends on it.
                                    timed.appeared()
                                    timed.choose(section)
                                    navigation.openTimed()
                                }
                                .disabled(isBusy)
                            }
                        }
                        .buttonStyle(.quiet)
                        if timed.isOffered, let timeable, !timeable.contains(section) {
                            Text("There aren’t enough unused questions for a timed \(section.title) section.").font(.subheadline).foregroundStyle(Color.quiet)
                        }
                    } else {
                        Text("Your course covers CARS, so practice it there.").foregroundStyle(Color.quiet)
                    }
                }
                if isBusy, timed.isOffered, lowest.sections.contains(where: \.hasTopics) {
                    Text("Finish your open study session before a timed section.").font(.subheadline).foregroundStyle(Color.quiet)
                }
            }
        }
        .padding(17).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .contain)
    }

    private var list: some View {
        let latestFirst = Array(scores.results.reversed())
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(showsAll ? latestFirst : Array(latestFirst.prefix(Self.limit))) { result in
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 16) { text(result).frame(minWidth: 380, maxWidth: .infinity, alignment: .leading); change(result) }
                    VStack(alignment: .leading, spacing: 10) { text(result); change(result) }
                }
                .padding(.vertical, 12)
                Color.line.frame(height: 1)
            }
            if latestFirst.count > Self.limit {
                Button(showsAll ? "Show fewer" : "Show all \(latestFirst.count) exams") { showsAll.toggle() }.buttonStyle(.quiet).padding(.top, 12)
            }
        }
    }

    private func text(_ result: ExamResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: result.exam.name).font(.body.weight(.semibold))
            Text(result.exam.day.withWeekday + (plan.exam(result.id) == nil ? " · Not in your exam plan" : "")).font(.subheadline).foregroundStyle(Color.quiet)
            if !result.sections.isEmpty {
                Text(result.sectionText).monospacedDigit()
                if let total = result.total { Text("Total \(total)").fontWeight(.semibold).monospacedDigit() } else if let missing = result.missingText { Text(missing).font(.subheadline).foregroundStyle(Color.quiet) }
            }
            if let subjects = result.subjectText { Text("Right by subject: \(subjects)").font(.subheadline).foregroundStyle(Color.quiet) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func change(_ result: ExamResult) -> some View {
        Button("Change") { navigation.sheet = .examScores(result.id) }.buttonStyle(.quiet).accessibilityLabel("Change scores for \(result.exam.name)")
    }
}

extension ExamSection: @retroactive Identifiable { public var id: Self { self } }

/// One section's scores over time. Each has its own small chart on the same scale, so four lines never cross.
private struct SectionTile: View {
    let section: ExamSection
    let scores: ExamScores

    var body: some View {
        let points = scores.points(section), last = points.last
        VStack(alignment: .leading, spacing: 8) {
            Text(section.title).font(.body.weight(.semibold))
            if let last {
                Text("\(last.score)").font(.display(34, relativeTo: .largeTitle)).monospacedDigit()
                plot(points).frame(height: 110).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                // An older score would otherwise look like the latest exam's.
                if last.exam.id != scores.results.last?.id { Text("From \(last.exam.name)").font(.subheadline).foregroundStyle(Color.quiet) }
                if let change = scores.change(section) { Text(change).font(.subheadline) }
            } else {
                Text("No score entered").font(.subheadline).foregroundStyle(Color.quiet)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.canvas, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.line) }
        .accessibilityElement(children: .ignore).accessibilityLabel(scores.spoken(section))
    }

    private func plot(_ points: [ExamScores.Point]) -> some View {
        VStack(spacing: 4) {
            Chart(Array(points.enumerated()), id: \.offset) { index, point in
                LineMark(x: .value("Exam", index), y: .value("Score", point.score)).lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                PointMark(x: .value("Exam", index), y: .value("Score", point.score)).symbolSize(64)
            }
            .foregroundStyle(Color.ring)
            .chartYScale(domain: ExamResult.scoreRange.lowerBound - 1...ExamResult.scoreRange.upperBound + 1)
            .chartXScale(domain: -0.5...Double(points.count) - 0.5)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: [118, 125, 132]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.line)
                    AxisValueLabel { if let score = value.as(Int.self) { Text("\(score)").font(.caption).monospacedDigit().foregroundStyle(Color.quiet) } }
                }
            }
            HStack {
                if let first = points.first { Text(first.exam.day.short) }
                if points.count > 1, let last = points.last { Spacer(minLength: 4); Text(last.exam.day.short) }
            }
            .font(.caption).foregroundStyle(Color.quiet).lineLimit(1).padding(.leading, points.count > 1 ? 30 : 0)
        }
    }
}

extension ExamScores {
    /// Everything a section's chart shows, for VoiceOver.
    func spoken(_ section: ExamSection) -> String {
        let points = points(section)
        guard !points.isEmpty else { return "\(section.title). No score entered." }
        return "\(section.title). " + points.map { "\($0.exam.name), \($0.exam.day.short): \($0.score)." }.joined(separator: " ") + (change(section).map { " \($0)." } ?? "")
    }
}

extension LocalDay {
    /// "Jan 2"
    var short: String { noon.formatted(.dateTime.month(.abbreviated).day()) }
}

// MARK: Today

/// One line below Today's suggestion, until she opens and fills it in, or closes it.
struct ScoreOffer: View {
    let prompt: ExamScorePrompt
    let plan: ExamPlanModel
    let exam: PracticeExam
    @Environment(Navigation.self) private var navigation

    var body: some View {
        HStack(spacing: 8) {
            Button { navigation.sheet = .examScores(exam.id) } label: {
                HStack(spacing: 10) {
                    Text(plan.unfinishedScores(exam) ?? "Add your scores from \(exam.name)").font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 48).contentShape(.rect)
            }
            Button { prompt.dismiss(exam) } label: { Image(systemName: "xmark").font(.body.weight(.semibold)).frame(minWidth: 48, minHeight: 48).contentShape(.rect) }
                .accessibilityLabel("Don’t ask about scores from \(exam.name)").accessibilityHint("You can still add them in Progress.")
        }
        .buttonStyle(.plain).hoverEffect()
        .padding(.leading, 18).padding(.trailing, 4).padding(.vertical, 2)
        .background(Color.paper, in: .rect(cornerRadius: 18)).overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.line) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("score-offer")
    }
}

// MARK: An exam's own page

struct ScoreSection: View {
    static let unreadable = "Your saved exam scores can’t be read. They may come from a newer version of Dendrite, so check TestFlight for an update. Nothing was changed."
    let plan: ExamPlanModel
    let exam: PracticeExam
    @State private var isOpen = false

    var body: some View {
        if plan.scores.isUnreadable {
            Section("Scores") { Text(Self.unreadable) }
        } else if plan.canEnterScores(exam) {
            let result = plan.scores.result(exam.id)
            Section("Scores") {
                if let result, !result.sections.isEmpty {
                    LabeledContent(result.total == nil ? "Total" : "Total, out of 528", value: result.total.map(String.init) ?? "Needs all four")
                    Text(result.sectionText).monospacedDigit()
                }
                if let subjects = result?.subjectText { Text("Right by subject: \(subjects)").font(.subheadline).foregroundStyle(Color.quiet) }
                Button(result != nil ? "Change your scores" : plan.scores.draft(exam.id) != nil ? "Finish entering your scores" : "Add your scores") { isOpen = true }.frame(minHeight: 44)
                    .sheet(isPresented: $isOpen) { ScoreSheet(plan: plan, examID: exam.id).preferredColorScheme(.light).tint(.evergreen) }
            }
        }
    }
}

// MARK: Entering them

struct ScoreSheet: View {
    private enum Field: Hashable { case section(ExamSection), right(ReportSubject), total(ReportSubject) }

    @State private var editor: ScoreEditor?
    @State private var showsSubjects: Bool
    @State private var confirmsDiscard = false
    @State private var confirmsDelete = false
    @FocusState private var field: Field?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.keys) private var ownKeys
    @ScaledMetric private var fieldWidth = 92.0

    init(plan: ExamPlanModel, examID: String) {
        let editor = ScoreEditor(plan, examID: examID)
        _editor = State(initialValue: editor)
        _showsSubjects = State(initialValue: editor?.draft.hasSubjects ?? false)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let editor { form(editor) } else { Text("This exam isn’t in your plan any more.").padding() }
            }
            .navigationTitle("Exam scores").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: leave)
                        .confirmationDialog("Leave without saving?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button("Leave without saving", role: .destructive) { discard() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(editor?.canSave != true) }
            }
        }
        .interactiveDismissDisabled(editor.map { $0.hasUnsaved || !$0.isKept } ?? false)
        .keys([.escape("Cancel", leave)] + (editor?.canSave == true ? [KeyAction(title: "Save", key: .return, modifiers: .command, run: save)] : []))
    }

    private func save() { if editor?.save() == true { dismiss() } }
    /// An entry emptied by hand is discarded too, in case that could not be saved as she typed.
    private func leave() { if editor?.hasUnsaved == true { confirmsDiscard = true } else { discard() } }
    private func discard() { if editor?.discard() ?? true { dismiss() } }

    private func form(_ editor: ScoreEditor) -> some View {
        @Bindable var editor = editor
        return Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: editor.exam.name).font(.body.weight(.semibold))
                    Text(editor.exam.day.withWeekday).font(.subheadline).foregroundStyle(Color.quiet)
                }
                .accessibilityElement(children: .combine)
            }
            Section {
                ForEach(ExamSection.allCases, id: \.self) { section in
                    row(section.title, problem: editor.draft.problem(section, isTyping: field == .section(section))) {
                        number($editor.draft[section], .section(section), "\(section.title) score", prompt: "118–132")
                    }
                }
                LabeledContent("Total") { Text(editor.totalText).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Color.ink) }.accessibilityElement(children: .combine).accessibilityIdentifier("score-total")
                if !editor.isKept {
                    Label("This can’t be kept if the app closes. Save it before you leave, and check that the iPad has free storage.", systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(Color.sideChain)
                }
            } header: { Text("Section scores") } footer: {
                Text("Leave any section empty if you don’t have it. Scores stay on this iPad and in its backups. They don’t change your topics, reviews or goals.")
            }
            Section {
                DisclosureGroup(isExpanded: $showsSubjects) {
                    ForEach(ReportSubject.allCases, id: \.self) { subject in
                        row(subject.title, problem: editor.draft.problem(subject, isTyping: field == .right(subject) || field == .total(subject))) {
                            HStack(spacing: 10) {
                                number($editor.draft[right: subject], .right(subject), "\(subject.title), number right", prompt: "Right")
                                Text("of").accessibilityHidden(true)
                                number($editor.draft[total: subject], .total(subject), "\(subject.title), number of questions", prompt: "Total")
                            }
                        }
                    }
                } label: { Text("Right answers by subject").frame(minHeight: 44) }
            } footer: { Text("Optional, if your course’s report shows them.") }
            if editor.original != nil {
                Section {
                    Button("Delete these scores", role: .destructive) { confirmsDelete = true }
                        .confirmationDialog("Delete the scores for \(editor.exam.name)?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button("Delete scores", role: .destructive) { if editor.delete() { dismiss() } }
                        } message: { Text("\(editor.hasReport ? "The score report you imported for it is deleted too. " : "")This can’t be undone. If the exam is in your plan, it stays there.") }
                }
            }
        }
        .alert((editor.problem ?? .save).title, isPresented: Binding(get: { editor.problem != nil }, set: { if !$0 { editor.problem = nil } })) {} message: {
            Text("\(editor.problem == .delete ? "Nothing changed." : "What you entered is still here.") Check that the iPad has free storage, then try again.")
        }
        // Ready to type. VoiceOver reads the page from the top instead.
        .task { if editor.original == nil, !editor.hasUnsaved, !UIAccessibility.isVoiceOverRunning { field = .section(.chemPhys) } }
    }

    private func row(_ title: String, problem: String?, @ViewBuilder _ fields: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if type.isAccessibilitySize {
                Text(title).accessibilityHidden(true)
                fields()
            } else {
                HStack(spacing: 12) { Text(title).accessibilityHidden(true); Spacer(minLength: 8); fields() }
            }
            if let problem { Text(problem).font(.subheadline).foregroundStyle(Color.sideChain) }
        }
    }

    private func number(_ text: Binding<String>, _ place: Field, _ label: String, prompt: String) -> some View {
        TextField(prompt, text: text).multilineTextAlignment(.center).monospacedDigit()
            .keyboardType(.numbersAndPunctuation).autocorrectionDisabled().submitLabel(next(place) == nil ? .done : .next)
            .focused($field, equals: place).leavesWithEscape()
            .onSubmit { if (ownKeys ?? .shared).note(.return, mayBeOnScreen: true) { field = next(place) } }
            .frame(width: type.isAccessibilitySize ? nil : fieldWidth).frame(minHeight: 44)
            .background(Color.canvas, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(field == place ? Color.ring : Color(hex: 0xC9D2C6), lineWidth: field == place ? 2 : 1) }
            .accessibilityLabel(label)
    }

    /// Down the sections, then across and down the subjects while they are open.
    private func next(_ place: Field) -> Field? {
        let fields = ExamSection.allCases.map(Field.section) + (showsSubjects ? ReportSubject.allCases.flatMap { [Field.right($0), .total($0)] } : [])
        return fields.firstIndex(of: place).flatMap { fields.dropFirst($0 + 1).first }
    }
}
