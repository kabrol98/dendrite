import DendriteCore
import SwiftUI

struct ProgressScreen: View {
    let study: StudyModel
    let plan: RecallPlan
    let sessions: PracticeModel
    let strengths: TopicStrengthModel
    let gaps: GapModel
    let guided: GuidedLessonShelf
    let exams: ExamPlanModel
    let timed: TimedSectionModel
    @Environment(Navigation.self) private var navigation
    /// A lesson whose removal would also delete connections, waiting for a yes.
    @State private var removing: StudyObservation?

    var body: some View {
        Page {
            Text("Progress").font(.display(44, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
            TopicStrengthCard(model: strengths, gaps: gaps, guided: guided)
            PracticeExamsCard(plan: exams, strengths: strengths, sessions: sessions, timed: timed)
            Columns { lessons } trailing: { recall }
            Columns { drawings } trailing: { upcoming }
            Columns { cards } trailing: { topics }
        }
        // Cards can become due while another screen is open.
        .onAppear { plan.refresh(); strengths.appeared() }
    }

    private var lessons: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Study history").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("Logged lessons show what you covered, not what you know. Remove any you didn’t cover.").foregroundStyle(Color.quiet)
            if study.lessons.isEmpty { Text("No lessons logged yet.").padding(.vertical, 8) }
            ForEach(study.lessons) { lesson in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: study.title(of: lesson.topicID)).font(.body.weight(.semibold))
                        Text(lesson.occurred.localDay.friendly).font(.subheadline).foregroundStyle(Color.quiet)
                    }
                    Spacer()
                    Button("Remove") { if study.connectionsLost(removing: lesson).isEmpty { study.removeLesson(lesson) } else { removing = lesson } }.buttonStyle(.quiet)
                        .accessibilityLabel("Remove \(study.title(of: lesson.topicID)), \(lesson.occurred.localDay.friendly)")
                }
            }
            Button("I just studied…", systemImage: "plus") { navigation.sheet = .log }.buttonStyle(.quiet).padding(.top, 6)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        .accessibilityElement(children: .contain)
        .alert("Remove this topic too?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, presenting: removing) { lesson in
            Button("Remove", role: .destructive) { study.removeLesson(lesson) }
            Button("Cancel", role: .cancel) {}
        } message: { lesson in
            let count = study.connectionsLost(removing: lesson).count
            Text("This is the only record of \(study.title(of: lesson.topicID)), so the topic and its \(count == 1 ? "connection" : "\(count) connections") go with it. This can’t be undone.")
        }
    }

    /// Not private, so a test can measure it.
    var upcoming: some View {
        VStack(alignment: .leading, spacing: 10) {
            let days = study.upcomingReviews(expected: plan.reviewDays, questions: sessions.bank.reviews(at: sessions.now))
            Text("Coming up").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text(days.isEmpty ? "No reviews yet. Cards you’ve practiced and some questions come back on their own." : "Reviews come back on their own. Open a day to see why.").foregroundStyle(Color.quiet)
            ForEach(days.prefix(Self.daysShown)) { day in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) { ForEach(day.reasons, id: \.self) { Text($0) } }
                        .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(day.title).font(.body.weight(.semibold))
                        Spacer()
                        Text(Self.reviews(day.count)).monospacedDigit()
                    }
                    .foregroundStyle(Color.ink).frame(minHeight: 44).accessibilityElement(children: .combine)
                }
            }
            if days.count > Self.daysShown { Text("\(Self.reviews(days.dropFirst(Self.daysShown).map(\.count).reduce(0, +))) after that.").foregroundStyle(Color.quiet) }
            if let new = plan.newSummary { Text(new).font(.footnote).foregroundStyle(Color.quiet).accessibilityIdentifier("new-cards") }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        .accessibilityElement(children: .contain)
    }

    private static let daysShown = 5
    private static func reviews(_ count: Int) -> String { "\(count) \(count == 1 ? "review" : "reviews")" }

    private var topics: some View {
        VStack(alignment: .leading, spacing: 12) {
            let studied = Set(study.lessons.map(\.topicID)), loose = study.unconnectedTopics.filter { studied.contains($0.id) }
            Text("Topic connections").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("See how your topics fit together, and correct anything that looks wrong.").foregroundStyle(Color.quiet)
            if let first = loose.first {
                Text(loose.count == 1 ? "\(study.title(of: first.id)) isn’t connected yet." : "\(loose.count) topics you logged aren’t connected yet.")
            }
            Button("View connections") { navigation.openConnections() }.buttonStyle(.quiet)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        .accessibilityElement(children: .contain)
    }

    private var drawings: some View {
        VStack(alignment: .leading, spacing: 12) {
            let standing = study.drawingStanding
            Text("Drawings").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("Your own latest rating of each side chain and functional group, kept apart from scored answers.").foregroundStyle(Color.quiet)
            ForEach([SelfGrade.matched, .partial, .missed, nil], id: \.self) { grade in
                fact(grade?.title ?? "Not drawn yet", standing[grade]?.count ?? 0, study.drawings.count)
            }
            let redo = [SelfGrade.missed, .partial].flatMap { standing[$0] ?? [] }
            if !redo.isEmpty {
                Text("\(Text("To redo:").bold()) \(redo.map(\.name).formatted(.list(type: .and)))").fixedSize(horizontal: false, vertical: true)
            }
            Flow {
                Button("Draw side chains") { navigation.openTopic(AminoAcidDeck.topicID, .draw) }
                if study.groups != nil { Button("Draw functional groups") { navigation.openTopic(FunctionalGroupDeck.topicID, .draw) } }
            }
            .buttonStyle(.quiet).padding(.top, 6)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        .accessibilityElement(children: .contain)
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your cards").font(.display(25)).accessibilityAddTraits(.isHeader)
            if plan.isUnreadable { Text(RecallPlan.unreadableNote) }
            Text("By your latest answer to each card. Cards you hid are left out.").foregroundStyle(Color.quiet)
            Text("\(RecallPlan.coreNote) \(plan.planNote)").font(.subheadline).foregroundStyle(Color.quiet).accessibilityIdentifier("core-cards")
            ForEach(plan.scoredRows) { fact($0.title, $0.count, $0.total) }
            Divider()
            Text("Your own ratings, kept apart from typed answers").font(.subheadline).foregroundStyle(Color.quiet)
            ForEach(plan.ratingRows) { fact($0.title, $0.count, $0.total) }
            Button("Open today’s review") { navigation.openReview() }.buttonStyle(.quiet).padding(.top, 6)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        .accessibilityElement(children: .contain)
    }

    private var recall: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Recall milestone").font(.display(25)).accessibilityAddTraits(.isHeader)
            StructureMilestone(study: study)
            fact("Structures recalled on a later day", study.milestone(.structure).retained, 20)
            fact("Codes recalled, both directions", study.milestone(.code).known, study.milestone(.code).total)
            Text(source).font(.footnote).foregroundStyle(Color.quiet)
            Button("Practice") { navigation.openTopic(AminoAcidDeck.topicID, .name) }.buttonStyle(.primary)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        .accessibilityElement(children: .contain)
    }

    private func fact(_ title: String, _ count: Int, _ total: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer()
            Text("\(count) of \(total)").font(.body.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var source: String {
        guard let practice = study.history.estimates[AminoAcidDeck.topicID] else { return "No amino acid practice yet." }
        return "Counts your latest unassisted typed answer for each card since \(practice.firstDay.friendly). Shown answers don’t count."
    }
}
