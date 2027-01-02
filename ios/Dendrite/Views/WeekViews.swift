import DendriteCore
import SwiftUI

/// Today's part of the week, on Today.
struct WeekCard: View {
    let week: WeekModel
    let gaps: GapModel
    @Environment(Navigation.self) private var navigation

    var body: some View {
        // Nothing to show while answers can't be read. The daily review says so.
        if !week.isUnreadable {
            VStack(alignment: .leading, spacing: 6) {
                Text("Your week").font(.display(25)).accessibilityAddTraits(.isHeader)
                if let notice = gaps.notice { Label(notice, systemImage: "checkmark.circle").foregroundStyle(Color.ring).frame(minHeight: 44).accessibilityIdentifier("gap-notice") }
                if week.isInTimedSection {
                    SectionFirst()
                } else if let plan = week.plan, let day = plan.days.first {
                    let today = week.today(day)
                    if today.rows.isEmpty, !week.hasNote { Text(plan.items.isEmpty && day.rest == nil && !today.hasExtra && today.due == 0 ? week.emptyWeek : week.emptyText(day)).foregroundStyle(Color.quiet).padding(.vertical, 4) }
                    WeekNoteRow(week: week, gaps: gaps)
                    WeekSuggestionRow(week: week)
                    if week.hasNote, !today.rows.isEmpty { Color.line.frame(height: 1) }
                    RowStack(items: today.rows) { row in WeekItemRow(week: week, row: row) }
                    WeekExtras(week: week, today: today)
                } else {
                    Text("Working out your week…").foregroundStyle(Color.quiet).padding(.vertical, 4)
                }
                Flow {
                    Button("See all 7 days", systemImage: "calendar") { navigation.openWeek() }
                    Button("Open notebook", systemImage: "bookmark") { navigation.openNotebook() }.accessibilityLabel("Open \(gaps.notebook.title)")
                }
                .buttonStyle(.quiet).padding(.top, 4)
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
            // The plan moves what is below it.
            .ignoresTapsAtFirst(week.plan)
            .onChange(of: gaps.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice).post() } }
            .task(id: week.calendar) { await week.update() }
            .accessibilityElement(children: .contain).accessibilityIdentifier("week-card")
        }
    }
}

/// Shown in place of the week while a timed section is open.
private struct SectionFirst: View {
    @Environment(Navigation.self) private var navigation
    var body: some View {
        Text("Your timed section is still open. Finish it first.").foregroundStyle(Color.quiet).padding(.vertical, 4)
        Button("Back to your section", systemImage: "timer") { navigation.openTimed() }.buttonStyle(.quiet)
    }
}

/// One thing to do. Tapping it opens exactly that.
private struct WeekRow: View {
    let row: WeekModel.Row
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 15) {
                IconTile(icon: row.isDone ? "checkmark" : row.item.icon, color: row.isDone ? .chosen : row.item.color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: row.title).font(.body.weight(.semibold))
                    Text(verbatim: row.why).font(.subheadline)
                    if let goal = row.goal, !row.why.contains(goal) { Text(verbatim: WeekModel.goalNote(goal)).font(.subheadline) }
                    Text(row.detail).font(.subheadline).foregroundStyle(Color.quiet)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading).padding(.vertical, 10).contentShape(.rect)
        }
        .buttonStyle(.plain).hoverEffect().accessibilityElement(children: .combine)
    }
}

/// With its menu, while there is something to change.
private struct WeekItemRow: View {
    let week: WeekModel
    let row: WeekModel.Row
    @Environment(Navigation.self) private var navigation

    var body: some View {
        HStack(spacing: 8) {
            WeekRow(row: row) { week.open(row.item, navigation) }
            if !row.isDone, !row.isOpen {
                Menu {
                    Button("Swap for something else", systemImage: "arrow.triangle.2.circlepath") { Task { await week.swap(row.item) } }
                    Button(row.item.isGap ? "Not today" : "Skip", systemImage: "forward.end") { week.skip(row.item) }
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).hoverEffect().disabled(week.isBusy).accessibilityLabel("Skip or swap \(row.title)")
            }
        }
    }
}

/// One question on something she mixed up before. What the mix-up was is not said here: it would be a hint.
private struct WeekNoteRow: View {
    nonisolated static let title = "One question to look back"
    let week: WeekModel
    let gaps: GapModel
    @Environment(Navigation.self) private var navigation

    var body: some View {
        if let note = week.note {
            HStack(spacing: 8) {
                LinkRow(title: Self.title, detail: note.isDone ? "Done" : "\(gaps.notebook.reason(note.entry)) \(WeekModel.minutes(WeekPlanner.questionSeconds)).", icon: note.isDone ? "checkmark" : "bookmark", color: note.isDone ? .chosen : .lilac) {
                    if note.isDone { navigation.openNotebook() } else { navigation.openComeback(note.entry.id) }
                }
                .accessibilityIdentifier("week-note")
                if !note.isDone {
                    Menu {
                        Button("Not today", systemImage: "forward.end") { gaps.notebook.notToday() }
                    } label: {
                        Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain).hoverEffect().accessibilityLabel("Skip \(Self.title.lowercasedFirst)")
                }
            }
        }
    }
}

/// Questions due again and work on a gap that don't fit in today's 30 minutes.
private struct WeekExtras: View {
    let week: WeekModel
    let today: WeekModel.Today

    var body: some View {
        if today.hasExtra {
            Text("If you have time").font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader).padding(.top, 8)
            if today.dueIfTime > 0 {
                DueQuestionsRow(week: week, due: today.dueIfTime, passages: today.passages)
                if !today.extra.isEmpty { Color.line.frame(height: 1) }
            }
            RowStack(items: today.extra) { row in WeekItemRow(week: week, row: row) }
        }
    }
}

private struct DueQuestionsRow: View {
    let week: WeekModel
    let due, passages: Int
    @Environment(Navigation.self) private var navigation

    var body: some View {
        WeekFixedRow(title: "Questions due again", detail: WeekModel.due(due, passages: passages), goal: week.goalNote(.missedQuestions), icon: "arrow.counterclockwise") {
            week.startReview(navigation)
        }
    }
}

/// Part of every day, so it can't be skipped here.
private struct WeekFixedRow: View {
    let title, detail: String
    let goal: String?
    let icon: String
    var isDone = false
    let action: () -> Void
    var body: some View {
        LinkRow(title: title, detail: [detail, goal].compactMap { $0 }.joined(separator: "\n"), icon: isDone ? "checkmark" : icon, color: isDone ? .chosen : .mint, action: action)
    }
}

private extension WeekItem {
    var isGap: Bool { if case .gap = activity { true } else { false } }
    var icon: String {
        switch activity {
        case .lesson: "book"
        case .practice: "checklist"
        case .recall: "rectangle.on.rectangle"
        case .gap: "leaf"
        case .checkUp: "stethoscope"
        }
    }
    var color: Color {
        switch activity {
        case .lesson: .lilac
        case .practice, .checkUp: .sage
        case .recall: .apricot
        case .gap: .mint
        }
    }
}

/// The next 7 days, and the check-up.
struct WeekPage: View {
    let week: WeekModel
    let plan: RecallPlan
    let review: RecallSession
    @Environment(Navigation.self) private var navigation

    var body: some View {
        Page {
            PageTitle(title: "Your week", detail: "About 30 minutes a day. Your daily review comes first.")
            if let notice = week.notice {
                Flow {
                    Label(notice.text, systemImage: "info.circle").foregroundStyle(Color.sideChain).frame(minHeight: 44).accessibilityIdentifier("week-notice")
                    if notice.canUndo { Button("Undo", systemImage: "arrow.uturn.backward") { week.undo() }.buttonStyle(.quiet).accessibilityLabel("Undo the change to your week") }
                }
            }
            if week.hasReplacedPlan {
                Text("This version of Dendrite couldn’t read your saved week, so it made a new one. Something you skipped may come back.").foregroundStyle(Color.quiet).accessibilityIdentifier("week-replaced")
            }
            if week.isUnreadable {
                Text("Your saved answers or exams can’t be read right now, so there is no plan. Nothing was changed. Close Dendrite and open it again.").card()
            } else if week.isInTimedSection {
                VStack(alignment: .leading, spacing: 6) { SectionFirst() }.card()
            } else if let days = week.plan?.days, let today = days.first {
                Columns(ratio: 1.1) {
                    VStack(spacing: 22) { card(today); CheckUpCard(week: week) }
                } trailing: { later(week.laterDays) }
            } else {
                Text("Working out your week…").foregroundStyle(Color.quiet).card()
            }
        }
        .keys(first.map { first in KeyAction.go(first.title, space: false) { open(first) } } ?? [], shown: first?.title)
        // Skipping moves the next item's button under the finger.
        .ignoresTapsAtFirst(week.plan)
        .onAppear { week.appeared(); review.refresh() }
        .task(id: week.calendar) { await week.update() }
        .onChange(of: week.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice.text).post() } }
    }

    /// What Return opens: the first thing today that isn't done, from the top. Nothing skips or swaps by key.
    private enum First {
        case section, review, due, item(WeekModel.Row), note(MixUpNotebook.Entry)
        var title: String { switch self { case .section: "Back to your section"; case .review: "Daily review"; case .due: "Questions due again"; case .item(let row): row.title; case .note: WeekNoteRow.title } }
    }

    private var first: First? {
        if week.isUnreadable { return nil }
        if week.isInTimedSection { return .section }
        guard let day = week.plan?.days.first else { return nil }
        let today = week.today(day)
        if day.rest == nil, (plan.offer?.count ?? 0) > 0 { return .review }
        if let open = today.rows.first, open.isOpen { return .item(open) }
        if today.due > 0 { return .due }
        if let note = week.note, !note.isDone { return .note(note.entry) }
        return today.rows.first { !$0.isDone }.map(First.item)
    }

    private func open(_ first: First) {
        switch first {
        case .section: navigation.openTimed()
        case .review: navigation.openReview()
        case .due: week.startReview(navigation)
        case .item(let row): week.open(row.item, navigation)
        case .note(let entry): navigation.openComeback(entry.id)
        }
    }

    private func card(_ day: WeekDay) -> some View {
        let today = week.today(day), isStarted = today.rows.first?.isOpen == true
        return VStack(alignment: .leading, spacing: 6) {
            Text("Today").font(.display(25)).accessibilityAddTraits(.isHeader)
            if day.rest == nil {
                let review = plan.today(isStarted: review.hasAnswers), hasCards = (plan.offer?.count ?? 0) > 0, isDone = !hasCards && self.review.hasAnswers
                WeekFixedRow(title: "Daily review", detail: hasCards ? review.line : isDone ? "Done" : "Nothing due today", goal: hasCards ? week.goalNote(.dueCards) : nil, icon: "rectangle.stack", isDone: isDone) { navigation.openReview() }
                // What she started goes before them.
                if !isStarted { due(today) }
            }
            if week.hasNote {
                Color.line.frame(height: 1)
                WeekNoteRow(week: week, gaps: week.gaps)
                WeekSuggestionRow(week: week)
            }
            // The rows say it all when there is nothing else.
            if !today.rows.isEmpty {
                if day.rest == nil { Color.line.frame(height: 1) }
                RowStack(items: today.rows) { row in WeekItemRow(week: week, row: row) }
                if isStarted { due(today) }
            } else if day.rest != nil || today.due == 0 && !today.hasExtra && !week.hasNote {
                if day.rest == nil { Color.line.frame(height: 1) }
                Text(week.emptyText(day)).foregroundStyle(Color.quiet).padding(.vertical, 6)
            }
            WeekExtras(week: week, today: today)
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func due(_ today: WeekModel.Today) -> some View {
        if today.due > 0 {
            Color.line.frame(height: 1)
            DueQuestionsRow(week: week, due: today.due, passages: today.passages)
        }
    }

    private func later(_ days: [WeekDay]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Next days").font(.display(25)).accessibilityAddTraits(.isHeader)
                Text("This can change each morning with what you practice.").font(.subheadline).foregroundStyle(Color.quiet)
            }
            ForEach(days) { day in
                let name = Text(day.day?.withWeekday ?? day.id).font(.body.weight(.semibold))
                if day.items.isEmpty, day.rest == nil {
                    Text("\(name)  \(Text(WeekModel.summary(day)).font(.subheadline).foregroundStyle(Color.quiet))")
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        name.accessibilityAddTraits(.isHeader)
                        if let text = WeekModel.load(day) { Text(text).font(.subheadline).foregroundStyle(Color.quiet) }
                        if day.items.isEmpty { Text(week.emptyText(day)).foregroundStyle(Color.quiet).padding(.vertical, 6) }
                        RowStack(items: week.rows(day.items, isToday: false, on: day.day)) { row in WeekItemRow(week: week, row: row) }
                    }
                }
                if day.id != days.last?.id { Color.line.frame(height: 1) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        .accessibilityElement(children: .contain)
    }

}

/// Optional, and there whether or not the week suggests one.
private struct CheckUpCard: View {
    let week: WeekModel
    @Environment(Navigation.self) private var navigation

    var body: some View {
        let state = week.checkUpState
        VStack(alignment: .leading, spacing: 12) {
            Text("Short check-up").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("Up to \(CheckUp.length) questions, each on a topic with too few answers so far. It helps find weak spots. It’s optional, and you can stop and come back.")
            if let last = week.lastCheckUp { Text("Your last one was on \(last.friendly).").font(.subheadline).foregroundStyle(Color.quiet) }
            switch state {
            case .open(let done, let total): Text("\(done) of \(total) answered").font(.subheadline.weight(.medium))
            case .blocked: Text("Finish your open study session first.").font(.subheadline)
            case .ready: EmptyView()
            }
            Flow {
                Button(title(state)) { Task { await week.startCheckUp(navigation) } }.buttonStyle(.quiet).disabled(week.isBusy)
                if week.canShowResults { Button("See results") { week.showResults(navigation) }.buttonStyle(.quiet) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
        .accessibilityElement(children: .contain)
    }

    private func title(_ state: WeekModel.CheckUpState) -> String {
        switch state {
        case .open: "Resume check-up"
        case .blocked: "Open your session"
        case .ready: "Start check-up"
        }
    }
}

/// What a check-up found, at the top of its report.
struct CheckUpSummary: View {
    let model: PracticeModel
    let report: SessionReport
    /// `nil` while it is worked out.
    @State private var results: [CheckUp.Result]?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your topics").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("One answer never decides a topic. These labels use all your answers without help.").foregroundStyle(Color.quiet)
            if let results {
                ForEach(CheckUp.Verdict.allCases, id: \.self) { verdict in
                    let found = results.filter { $0.verdict == verdict }
                    if !found.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(Self.title(verdict)).font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            ForEach(found) { result in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.topic.name)
                                    Text(Self.detail(result)).font(.subheadline).foregroundStyle(Color.quiet)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
        .accessibilityElement(children: .contain).accessibilityIdentifier("check-up-results")
        // Hiding a question changes them.
        .task(id: report.items.map(\.id)) { results = await model.checkUpResults(report) }
    }

    static func title(_ verdict: CheckUp.Verdict) -> String {
        switch verdict {
        case .needsWork: "Need work"
        case .gettingThere: "Getting there"
        case .fine: "Look fine"
        case .notEnough: "Not enough yet"
        }
    }

    static func detail(_ result: CheckUp.Result) -> String {
        guard result.answers.total > 0 else { return "No answers without help yet" }
        let share = "\(result.answers.correct) of \(result.answers.total) right so far"
        return result.missing > 0 ? "\(share). \(result.missing) more \(result.missing == 1 ? "answer" : "answers") will tell." : share
    }
}
