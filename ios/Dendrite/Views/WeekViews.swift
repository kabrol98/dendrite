import DendriteCore
import SwiftUI

/// Today's part of the week, on Today.
struct WeekCard: View {
    let week: WeekModel
    @Environment(Navigation.self) private var navigation

    var body: some View {
        // Nothing to show while answers can't be read. The daily review says so.
        if !week.isUnreadable {
            VStack(alignment: .leading, spacing: 6) {
                Text("Your week").font(.display(25)).accessibilityAddTraits(.isHeader)
                if let day = week.plan?.days.first {
                    if day.items.isEmpty { Text(week.plan?.items.isEmpty == true && day.rest == nil ? week.emptyWeek : week.emptyText(day)).foregroundStyle(Color.quiet).padding(.vertical, 4) }
                    RowStack(items: week.rows(day.items)) { row in WeekRow(row: row) { week.open(row.item, navigation) } }
                } else {
                    Text("Working out your week…").foregroundStyle(Color.quiet).padding(.vertical, 4)
                }
                Button("See all 7 days", systemImage: "calendar") { navigation.openWeek() }.buttonStyle(.quiet).padding(.top, 4)
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
            // The plan moves what is below it.
            .ignoresTapsAtFirst(week.plan?.items.map(\.id))
            .task(id: week.calendar) { await week.update() }
            .accessibilityElement(children: .contain).accessibilityIdentifier("week-card")
        }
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
                    Text(verbatim: row.item.why).font(.subheadline)
                    if let goal = row.item.goal, !row.item.why.contains(goal) { Text(verbatim: WeekModel.goalNote(goal)).font(.subheadline) }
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

private extension WeekItem {
    var icon: String {
        switch activity {
        case .lesson: "book"
        case .practice: "checklist"
        case .recall: "rectangle.on.rectangle"
        case .checkUp: "stethoscope"
        }
    }
    var color: Color {
        switch activity {
        case .lesson: .lilac
        case .practice, .checkUp: .sage
        case .recall: .apricot
        }
    }
}

/// The next 7 days, and the check-up.
struct WeekPage: View {
    let week: WeekModel
    let sessions: PracticeModel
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
            } else if let days = week.plan?.days, let today = days.first {
                Columns(ratio: 1.1) {
                    VStack(spacing: 22) { card(today); CheckUpCard(week: week) }
                } trailing: { later(days.dropFirst()) }
            } else {
                Text("Working out your week…").foregroundStyle(Color.quiet).card()
            }
        }
        // Skipping moves the next item's button under the finger.
        .ignoresTapsAtFirst(week.plan)
        .onAppear { week.appeared(); review.refresh() }
        .task(id: week.calendar) { await week.update() }
        .onChange(of: week.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice.text).post() } }
    }

    private func card(_ day: WeekDay) -> some View {
        let due = week.dueQuestions, fits = week.questionsFit(day)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Today").font(.display(25)).accessibilityAddTraits(.isHeader)
            if day.rest == nil {
                let today = plan.today(isStarted: review.hasAnswers), hasCards = (plan.offer?.count ?? 0) > 0
                fixed("Daily review", hasCards ? today.line : review.hasAnswers ? "Done" : "Nothing due today", hasCards ? week.goalNote(.dueCards) : nil, "rectangle.stack", isDone: !hasCards && review.hasAnswers) { navigation.openReview() }
                if due > 0, fits {
                    Color.line.frame(height: 1)
                    dueQuestions(due)
                }
            }
            // The rows say it all when there is nothing else.
            if day.rest != nil || due == 0 || !day.items.isEmpty {
                if day.rest == nil { Color.line.frame(height: 1) }
                items(day, isToday: true)
            }
            if day.rest == nil, due > 0, !fits {
                Text("If you have time").font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader).padding(.top, 8)
                dueQuestions(due)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
        .accessibilityElement(children: .contain)
    }

    private func dueQuestions(_ due: Int) -> some View {
        fixed("Questions due again", "\(due) \(due == 1 ? "question" : "questions") · \(WeekModel.minutes(due * WeekPlanner.questionSeconds).lowercasedFirst)", week.goalNote(.missedQuestions), "arrow.counterclockwise", isDone: false) {
            sessions.startReview()
            navigation.openPractice()
        }
    }

    /// Part of every day, so it can't be skipped here.
    private func fixed(_ title: String, _ detail: String, _ goal: String?, _ icon: String, isDone: Bool, _ action: @escaping () -> Void) -> some View {
        LinkRow(title: title, detail: [detail, goal].compactMap { $0 }.joined(separator: "\n"), icon: isDone ? "checkmark" : icon, color: isDone ? .chosen : .mint, action: action)
    }

    @ViewBuilder private func items(_ day: WeekDay, isToday: Bool) -> some View {
        if day.items.isEmpty { Text(week.emptyText(day)).foregroundStyle(Color.quiet).padding(.vertical, 6) }
        RowStack(items: week.rows(day.items, isToday: isToday)) { row in
            HStack(spacing: 8) {
                WeekRow(row: row) { week.open(row.item, navigation) }
                if !row.isDone { options(row) }
            }
        }
    }

    private func options(_ row: WeekModel.Row) -> some View {
        Menu {
            Button("Swap for something else", systemImage: "arrow.triangle.2.circlepath") { Task { await week.swap(row.item) } }
            Button("Skip", systemImage: "forward.end") { week.skip(row.item) }
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).hoverEffect().disabled(week.isBusy).accessibilityLabel("Skip or swap \(row.title)")
    }

    private func later(_ days: ArraySlice<WeekDay>) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Next days").font(.display(25)).accessibilityAddTraits(.isHeader)
                Text("This can change each morning with what you practice.").font(.subheadline).foregroundStyle(Color.quiet)
            }
            ForEach(Array(days)) { day in
                let name = Text(day.day?.withWeekday ?? day.id).font(.body.weight(.semibold))
                if day.items.isEmpty, day.rest == nil {
                    Text("\(name)  \(Text(WeekModel.summary(day)).font(.subheadline).foregroundStyle(Color.quiet))")
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        name.accessibilityAddTraits(.isHeader)
                        if let text = load(day) { Text(text).font(.subheadline).foregroundStyle(Color.quiet) }
                        items(day, isToday: false)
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

    private func load(_ day: WeekDay) -> String? {
        let parts = [day.reviewSeconds > 0 ? "Daily review, \(WeekModel.minutes(day.reviewSeconds).lowercasedFirst)" : nil,
                     day.questions > 0 ? "\(day.questions) \(day.questions == 1 ? "question" : "questions") due again" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
