import DendriteCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: Importing

/// Picks a PDF in Files, reads it here, and opens the page to check it.
struct ImportReportButton: View {
    let plan: ExamPlanModel
    @State private var isExplaining = false
    @State private var isChoosing = false
    @State private var isReading = false
    @State private var open: ReportImport?
    @State private var failure: ReportFile.Failure?
    static let howToSave = "Before you save the report as a PDF, tap the small arrow beside each subject on your course’s page, so the topics under it show. Then choose the PDF here."

    var body: some View {
        if !plan.isUnreadable, !plan.scores.isUnreadable, !plan.reports.isUnreadable {
            Button(isReading ? "Reading the report…" : "Import a report", systemImage: "doc.badge.plus") { isExplaining = true }
                .disabled(isReading).accessibilityHint("Choose the PDF of your course’s score report.")
                .alert("Import a score report", isPresented: $isExplaining) {
                    Button("Choose the PDF") { isChoosing = true }
                    Button("Cancel", role: .cancel) {}
                } message: { Text(Self.howToSave) }
                .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.pdf]) { result in Task { await read(result) } }
                .sheet(item: $open) { ReportReviewSheet(model: $0).preferredColorScheme(.light).tint(.evergreen).pageSized() }
                .alert("That report can’t be read", isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }, presenting: failure) { _ in
                    Button("Type it in") { open = ReportImport(plan) }
                    Button("Cancel", role: .cancel) {}
                } message: { Text(ReportFile.message(for: $0)) }
        }
    }

    private func read(_ result: Result<URL, any Error>) async {
        guard !isReading else { return }
        guard case .success(let url) = result else { failure = .unavailable; return }
        isReading = true
        defer { isReading = false }
        switch await Task.detached(priority: .userInitiated, operation: { Result { () throws(ReportFile.Failure) in try ReportFile.read(url) } }).value {
        case .success(let reading): open = ReportImport(plan, reading)
        case .failure(let reason): failure = reason
        }
    }
}

/// What was read, every value in a field. Nothing is saved before Save.
struct ReportReviewSheet: View {
    @State private var model: ReportImport
    @State private var closed: Set<String>
    @State private var confirmsDiscard = false
    @FocusState private var field: ReportDraft.Field?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.keys) private var ownKeys
    @ScaledMetric private var fieldWidth = 82.0

    init(model: ReportImport) {
        _model = State(initialValue: model)
        // Typed in by hand, most reports have only some of this.
        _closed = State(initialValue: model.reading == nil ? Set(ReportPart.groups.dropFirst(2).map(\.title) + [Self.answers]) : [])
    }
    private static let answers = "Changed and flagged answers"

    var body: some View {
        // Worked out once for the whole page.
        let check = model.draft.check
        return NavigationStack {
            Form {
                Section {
                    Text(model.reading == nil ? "Enter what your report shows, and leave the rest empty." : "Check these against your report. What couldn’t be read is empty and marked. Nothing is saved yet.")
                }
                exam(check)
                scores(check)
                ForEach(ReportPart.groups, id: \.title) { group in rows(group.title, group.parts, check) }
                answers
                Section {} footer: {
                    Text("From tomorrow, Your week also suggests topics from the areas that went worst, if you have too few answers on them. Nothing planned for today moves, and your topic labels, reviews and goals stay as they are.\n\nThis stays on this iPad and in its backups. It isn’t sent to ChatGPT or shared, and the PDF isn’t kept.")
                }
            }
            .navigationTitle(model.reading == nil ? "Type in a report" : "Check your report").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: leave)
                        .confirmationDialog("Leave without saving?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button("Leave without saving", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!model.canSave) }
            }
        }
        .alert(model.questionTitle, isPresented: $model.asks) {
            Button("Check again", role: .cancel) {}
            Button("Save anyway", action: saveAnyway)
        } message: { Text(verbatim: model.questions.joined(separator: "\n\n")) }
        .interactiveDismissDisabled()
        .keys([.escape("Cancel", leave)] + (model.canSave ? [KeyAction(title: "Save", key: .return, modifiers: .command, run: save)] : []))
        .alert("That could not be saved", isPresented: $model.saveFailed) {} message: { Text("What you see is still here. Check that the iPad has free storage, then try again.") }
    }

    private func save() { if model.save() { dismiss() } }
    private func saveAnyway() { if model.save(isConfirmed: true) { dismiss() } }
    private func leave() { if model.hasEdits { confirmsDiscard = true } else { dismiss() } }

    // MARK: The exam

    private func exam(_ check: ReportCheck) -> some View {
        Section("Exam") {
            stack("Name", id: "name") {
                TextField("Name of the exam", text: $model.draft.name).multilineTextAlignment(type.isAccessibilitySize ? .leading : .trailing).frame(minHeight: 44).accessibilityLabel("Name of the exam")
            }
            if model.draft.name.trimmingCharacters(in: .whitespaces).isEmpty { mark(model.reading == nil ? "Enter a name for it." : "The name wasn’t found. Enter one.") }
            if let day = model.draft.day {
                DatePicker("Day you took it", selection: Binding { day.noon } set: { model.draft.day = LocalDay(containing: $0, in: .current) }, in: ...max(day, model.plan.today).noon, displayedComponents: .date).frame(minHeight: 44)
            } else {
                Button("Choose the day you took it") { model.draft.day = model.plan.today }.frame(minHeight: 44)
            }
            if let problem = model.dayProblem { mark(model.reading == nil && model.draft.day == nil ? "Dendrite needs the day to save this." : problem) } else if model.isUncertain(.day, check) { mark("This day may be cut off in the file. Check it against your report.") }
            if !model.candidates.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Is this one of these exams?").font(.body.weight(.semibold))
                    ForEach(model.candidates) { exam in option("Yes, \(exam.name), \(exam.day.withWeekday)", .exam(exam.id)) }
                    option("No, save it as an exam of its own", .own)
                }
                .padding(.vertical, 4)
                if model.needsChoice { mark("Choose one before you save.") }
            }
            if let note = model.replaceNote { Label(note, systemImage: "arrow.triangle.2.circlepath").accessibilityIdentifier("replace-note") }
        }
    }

    private func option(_ title: String, _ target: ReportImport.Target) -> some View {
        let isChosen = model.choice == target
        return Button { model.choice = target } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
                Text(verbatim: title).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.quiet(selected: isChosen)).accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // MARK: Scores

    private func scores(_ check: ReportCheck) -> some View {
        Section("Scores") {
            ForEach(ExamSection.allCases, id: \.self) { section in
                let text = model.draft[.score(section)]
                stack(section.title, id: section.rawValue) { number(.score(section), "\(section.title) score", prompt: "118–132") }
                if let problem = model.draft.problem(score: section) { if field != .score(section) { mark(problem) } } else if text.isEmpty { missing() } else {
                    if model.isWorkedOut(section) { note("Worked out from the total and the other three. It isn’t in the file.") }
                    if model.isUncertain(.score(section), check) { doubt }
                }
            }
            stack("Total", id: "total") { number(.total, "Total score", prompt: "472–528") }
            if let problem = model.draft.totalProblem { if field != .total { mark(problem) } } else if model.draft[.total].isEmpty { missing() } else if model.isUncertain(.total, check) { doubt }
            problems(nil, check)
        }
    }

    // MARK: Rows

    /// Psychology and sociology are one row in some reports and two in others. Only what this one has is asked for.
    private func shown(_ parts: [ReportPart]) -> [ReportPart] {
        guard let rows = model.reading?.rows else { return parts }
        let separate: [ReportPart] = [.subject(.psychology), .subject(.sociology)], isSeparate = separate.contains { rows[$0] != nil }
        return rows[.psychSoc] == nil && !isSeparate ? parts : parts.filter { part in separate.contains(part) ? isSeparate : part != .psychSoc || rows[.psychSoc] != nil }
    }

    private func rows(_ title: String, _ parts: [ReportPart], _ check: ReportCheck) -> some View {
        Section {
            DisclosureGroup(isExpanded: isOpen(title)) {
                ForEach(shown(parts), id: \.self) { part in
                    let name = part.title, right = model.draft[.right(part)], total = model.draft[.questions(part)]
                    stack(name, id: part.rawValue) {
                        HStack(spacing: 10) {
                            number(.right(part), "\(name), number right", prompt: "Right")
                            Text("of").accessibilityHidden(true)
                            number(.questions(part), "\(name), number of questions", prompt: "Total")
                        }
                    }
                    if let problem = model.draft.problem(part) { if field != .right(part), field != .questions(part) { mark(problem) } } else if right.isEmpty {
                        if model.reading?.conflicting.contains(part) == true, total.isEmpty { mark("The file has this twice, with different numbers. Enter the right ones from your report.") } else if total.isEmpty { missing() } else {
                            // Said once below, for the group.
                            if !isPicture(part) { mark("The number right wasn’t found. Without it, this row isn’t saved.") }
                        }
                    } else if model.isUncertain(.row(part), check) { doubt }
                }
                if shown(parts).contains(where: { isPicture($0) && model.draft[.right($0)].isEmpty && !model.draft[.questions($0)].isEmpty }) {
                    mark("The file shows these numbers right only in pictures, so they couldn’t be read. A row without one isn’t saved.")
                }
                problems(title, check)
                if title == "By section" { ForEach(ExamSection.allCases, id: \.self) { section in if let problem = model.passageProblem(section) { mark(problem) } } }
            } label: { Text(title).font(.body.weight(.semibold)).frame(minHeight: 44) }
        } footer: { if title == "By section" { Text("Right answers, out of the number of questions.") } }
    }

    private func isPicture(_ part: ReportPart) -> Bool { if case .passage = part { model.reading != nil } else { false } }

    private var answers: some View {
        Section {
            DisclosureGroup(isExpanded: isOpen(Self.answers)) {
                single("Changed from wrong to right", .gained)
                single("Changed from right to wrong", .lost)
                single("Changed from wrong to wrong", .same)
                group(ReportDraft.changes)
                single("Flagged and right", .flaggedRight)
                single("Flagged and not answered", .flaggedOpen)
                single("Flagged and wrong", .flaggedWrong)
                group(ReportDraft.flagged)
            } label: { Text(Self.answers).font(.body.weight(.semibold)).frame(minHeight: 44) }
        }
    }
    private func single(_ title: String, _ place: ReportDraft.Field) -> some View { stack(title, id: title) { number(place, title, prompt: "Number") } }
    @ViewBuilder private func group(_ fields: [ReportDraft.Field]) -> some View {
        if let problem = model.draft.problem(group: fields) { if !fields.contains(where: { $0 == field }) { mark(problem) } } else if fields.allSatisfy({ model.draft[$0].isEmpty }) { missing() }
    }

    private func isOpen(_ title: String) -> Binding<Bool> { Binding { !closed.contains(title) } set: { if $0 { closed.remove(title) } else { closed.insert(title) } } }

    // MARK: Parts

    @ViewBuilder private func problems(_ group: String?, _ check: ReportCheck) -> some View {
        ForEach(check.problems.filter { $0.group == group }, id: \.self) { mark($0.text) }
    }
    private func mark(_ text: String) -> some View { Label(text, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(Color.sideChain) }
    private func note(_ text: String) -> some View { Label(text, systemImage: "plus.forwardslash.minus").font(.subheadline).foregroundStyle(Color.quiet) }
    private var doubt: some View { mark("This may be wrong. Check it against your report.") }
    /// Only for a file: typed in, an empty field needs no explanation.
    @ViewBuilder private func missing() -> some View { if model.reading != nil { mark("Not found in the file.") } }

    @ViewBuilder private func stack(_ title: String, id: String, @ViewBuilder _ fields: () -> some View) -> some View {
        Group {
            if type.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) { Text(title).accessibilityHidden(true); fields() }
            } else {
                HStack(spacing: 12) { Text(title).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true); Spacer(minLength: 8); fields() }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("report-\(id)")
    }

    private func number(_ place: ReportDraft.Field, _ label: String, prompt: String) -> some View {
        TextField(prompt, text: $model.draft[place]).multilineTextAlignment(.center).monospacedDigit()
            .keyboardType(.numbersAndPunctuation).autocorrectionDisabled().submitLabel(.next)
            .focused($field, equals: place).leavesWithEscape()
            .onSubmit { if (ownKeys ?? .shared).note(.return, mayBeOnScreen: true) { field = next(place) } }
            .frame(width: type.isAccessibilitySize ? nil : fieldWidth).frame(minHeight: 44)
            .background(Color.canvas, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(field == place ? Color.ring : Color(hex: 0xC9D2C6), lineWidth: field == place ? 2 : 1) }
            .accessibilityLabel(label)
    }

    /// Down the page, through the groups that are open.
    private func next(_ place: ReportDraft.Field) -> ReportDraft.Field? {
        let fields = ExamSection.allCases.map(ReportDraft.Field.score) + [.total]
            + ReportPart.groups.filter { !closed.contains($0.title) }.flatMap { shown($0.parts) }.flatMap { [.right($0), .questions($0)] }
            + (closed.contains(Self.answers) ? [] : ReportDraft.changes + ReportDraft.flagged)
        return fields.firstIndex(of: place).flatMap { fields.dropFirst($0 + 1).first }
    }
}

private extension View {
    /// Room for many rows. Before iPadOS 18 a sheet has its usual size.
    @ViewBuilder func pageSized() -> some View { if #available(iOS 18, *) { presentationSizing(.page) } else { self } }
}

// MARK: Progress

/// Imported reports by foundational concept, the newest first and open. Numbers only.
struct ReportsSection: View {
    let plan: ExamPlanModel
    @State private var toggled: Set<String> = []
    @State private var open: ExamReport?
    @State private var confirmsNew = false
    @State private var startFailed = false

    var body: some View {
        let reports = plan.reports.reports
        if plan.reports.isUnreadable {
            VStack(alignment: .leading, spacing: 12) {
                Text("Your imported score reports can’t be read. They may come from a newer version of Dendrite, so check TestFlight for an update. Nothing was changed.")
                Button("Start over with reports") { confirmsNew = true }.buttonStyle(.quiet)
                    .confirmationDialog("Set aside the reports that can’t be read?", isPresented: $confirmsNew, titleVisibility: .visible) {
                        Button("Set them aside and start over") { startFailed = !plan.reports.startOver() }
                    } message: { Text("They stay in this iPad’s data and in its backups, but Dendrite won’t show them. Your scores, exams and study history stay as they are.") }
            }
            .alert("That could not be saved", isPresented: $startFailed) {} message: { Text("Nothing changed. Check that the iPad has free storage, then try again.") }
        } else if !reports.reports.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your score reports").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("Right answers by foundational concept. Each covers many topics, so it shows where to look.").font(.subheadline).foregroundStyle(Color.quiet)
                ForEach(reports.reports.reversed()) { report in
                    let isLatest = report.id == reports.reports.last?.id
                    DisclosureGroup(isExpanded: Binding { toggled.contains(report.id) != isLatest } set: { isOpen in if isOpen == isLatest { toggled.remove(report.id) } else { toggled.insert(report.id) } }) {
                        VStack(alignment: .leading, spacing: 0) {
                            ReportAreaRows(reports: reports, report: report)
                            Button("Everything in this report", systemImage: "list.bullet.rectangle") { open = report }.buttonStyle(.quiet).padding(.vertical, 12)
                                .accessibilityLabel("Everything in the report on \(report.exam.name)")
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: report.exam.name).font(.body.weight(.semibold))
                            Text(report.exam.day.withWeekday).font(.subheadline).foregroundStyle(Color.quiet)
                        }
                        .multilineTextAlignment(.leading).foregroundStyle(Color.ink).frame(minHeight: 48).accessibilityElement(children: .combine)
                    }
                }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("score-reports")
            .sheet(item: $open) { ReportDetail(plan: plan, report: $0).closesWithEscape().preferredColorScheme(.light).tint(.evergreen).pageSized() }
        }
    }
}

struct ReportAreaRows: View {
    let reports: ExamReports
    let report: ExamReport

    var body: some View {
        let areas = ReportPart.areas.filter { report.counts[.area($0)] != nil }
        VStack(alignment: .leading, spacing: 0) {
            if areas.isEmpty { Text("This report has no results by foundational concept.").foregroundStyle(Color.quiet).padding(.vertical, 8) }
            ForEach(areas, id: \.self) { area in
                let count = report.counts[.area(area)]!, move = reports.moveText(area, on: report.id)
                VStack(alignment: .leading, spacing: 2) {
                    CountRow(title: ReportPart.area(area).title, count: count)
                    if let move { Text(move).font(.subheadline).foregroundStyle(Color.quiet) }
                }
                .padding(.vertical, 8).accessibilityElement(children: .ignore)
                .accessibilityLabel("Foundational concept \(area), \(ReportPart.areaName(area)). \(count.text) right, \(count.percent).\(move.map { " \($0)." } ?? "")")
                Color.line.frame(height: 1)
            }
        }
    }
}

private struct CountRow: View {
    let title: String
    let count: ExamResult.Count
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
        layout {
            Text(title).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Text("\(Text(count.text).fontWeight(.semibold)) · \(count.percent)").monospacedDigit()
        }
    }
}

/// All of one report, as it was saved.
struct ReportDetail: View {
    let plan: ExamPlanModel
    let report: ExamReport
    @State private var confirmsDelete = false
    @State private var deleteFailed = false
    @Environment(\.dismiss) private var dismiss

    private func count(_ part: ReportPart) -> ExamResult.Count? {
        if case .subject(let subject) = part { plan.scores.result(report.id)?.subjects[subject] } else { report.counts[part] }
    }

    var body: some View {
        let total = report.total(with: plan.scores.result(report.id))
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: report.exam.name).font(.body.weight(.semibold))
                        Text(report.exam.day.withWeekday).font(.subheadline).foregroundStyle(Color.quiet)
                    }
                    .accessibilityElement(children: .combine)
                    if let result = plan.scores.result(report.id), !result.sections.isEmpty { Text(result.sectionText).monospacedDigit() }
                    if let score = total.score { LabeledContent("Total", value: "\(score)") }
                    if let note = total.note { Text(note).font(.subheadline).foregroundStyle(Color.quiet) }
                    if let section = report.workedOut { Text("\(section.title) was worked out from the total and the other three. It wasn’t in the file.").font(.subheadline).foregroundStyle(Color.quiet) }
                }
                ForEach(ReportPart.groups, id: \.title) { group in
                    let parts = group.parts.filter { count($0) != nil }
                    if !parts.isEmpty {
                        Section(group.title) { ForEach(parts, id: \.self) { part in CountRow(title: part.title, count: count(part)!).accessibilityElement(children: .combine) } }
                    }
                }
                if let changes = report.changes {
                    Section("Changed answers") {
                        LabeledContent("From wrong to right", value: "\(changes.wrongToRight)")
                        LabeledContent("From right to wrong", value: "\(changes.rightToWrong)")
                        LabeledContent("From wrong to wrong", value: "\(changes.wrongToWrong)")
                    }
                }
                if let flagged = report.flagged {
                    Section("Flagged questions") {
                        LabeledContent("Right", value: "\(flagged.right)")
                        LabeledContent("Not answered", value: "\(flagged.unanswered)")
                        LabeledContent("Wrong", value: "\(flagged.wrong)")
                    }
                }
                Section {
                    Button("Delete this report", role: .destructive) { confirmsDelete = true }.frame(minHeight: 44)
                        .confirmationDialog("Delete the report on \(report.exam.name)?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button("Delete report", role: .destructive) { if plan.reports.delete(report.id) { dismiss() } else { deleteFailed = true } }
                        } message: { Text("This can’t be undone. Its section scores and separate subjects stay with the exam’s scores.") }
                } footer: { Text("To correct a number, import or type in the report again. It replaces this one.") }
            }
            .navigationTitle("Score report").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("That could not be deleted", isPresented: $deleteFailed) {} message: { Text("Nothing changed. Check that the iPad has free storage, then try again.") }
        }
    }
}
