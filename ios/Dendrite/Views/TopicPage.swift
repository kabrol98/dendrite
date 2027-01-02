import DendriteCore
import SwiftUI

extension RecallExercise {
    func title(on topicID: String) -> String {
        switch self {
        case .name: "Name it"
        case .code: "Codes"
        case .draw: "Draw it"
        case .find: "Find the groups"
        case .facts: "Fact cards"
        case .solve: "Solve it"
        case .equation: "Equations"
        case .order: "Put in order"
        case .enzyme: "Name the enzyme"
        case .control: "What controls it"
        }
    }

    func detail(on topicID: String) -> String {
        switch self {
        case .name: topicID == FunctionalGroupDeck.topicID ? "See a group, type its name" : "See a structure, type its name"
        case .code: "One-letter code to name, and back"
        case .draw: topicID == FunctionalGroupDeck.topicID ? "See a name, draw the group" : "See a name, draw the side chain"
        case .find: "See a molecule, name its groups"
        case .facts: topicID == AminoAcidDeck.topicID ? "Charge, classes and peptide bonds" : "Type or say short answers"
        case .solve: "Work out a number"
        case .equation: "See its use, recall the equation"
        case .order: "Steps of a pathway"
        case .enzyme: "See a reaction, type its enzyme"
        case .control: "See a step, recall its controls"
        }
    }
}

/// One topic in Recall: pick what to practice and how much.
struct TopicPage: View {
    let study: StudyModel
    let plan: RecallPlan
    let session: RecallSession
    let practice: PracticeModel
    let catalog: TopicCatalog
    let guided: GuidedLessonShelf
    let topicID: String
    @Environment(Navigation.self) private var navigation
    /// `nil` is a mix.
    @State private var exercise: RecallExercise?
    @State private var length: Int?
    @State private var showsCards = false

    init(study: StudyModel, plan: RecallPlan, session: RecallSession, practice: PracticeModel, catalog: TopicCatalog, guided: GuidedLessonShelf, topicID: String, exercise: RecallExercise?) {
        (self.study, self.plan, self.session, self.practice, self.catalog, self.guided, self.topicID) = (study, plan, session, practice, catalog, guided, topicID)
        _exercise = State(initialValue: exercise)
    }

    var body: some View {
        Page {
            PageTitle(title: plan.name(of: topicID), detail: catalog.topic(topicID)?.category)
            Columns { main } trailing: { more }
        }
        .onAppear { catalog.opened(topicID); session.refresh() }
        .keys(isPaused ? KeyAction.go("Continue", space: false) { navigation.openSession(topicID) }
            : plan.schedule?.topicCards(topicID).isEmpty == false ? KeyAction.go("Start recall", space: false, begin) : [], shown: isPaused)
        .sheet(isPresented: $showsCards) { CardBrowser(plan: plan, study: study, catalog: catalog, topicID: topicID).closesWithEscape().preferredColorScheme(.light).tint(.evergreen) }
    }

    // MARK: What to practice

    private var isPaused: Bool { session.isPaused && session.round.topicID == topicID }

    private var main: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let schedule = plan.schedule {
                let exercises = schedule.exercises(topicID: topicID), count = schedule.topicCards(topicID).count
                if count == 0 {
                    Text("Nothing to practice here").font(.display(25)).accessibilityAddTraits(.isHeader)
                    Text("You’ve hidden or skipped every card on this topic. You can bring them back from Hidden and skipped, in Recall.")
                } else {
                    if exercises.count > 1 { choices(exercises) } else {
                        Text(TopicCatalog.items(count, "card")).font(.display(25)).accessibilityAddTraits(.isHeader)
                        Text("Type short answers, or say the answer and rate yourself.")
                    }
                    lengths(schedule.sessionLengths(topicID: topicID, exercise))
                    start(schedule)
                    Text("Misses come back in your daily review. A right answer moves a review only if the card is due.").font(.footnote).foregroundStyle(Color.quiet)
                }
            } else {
                Text(RecallPlan.unreadableNote)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        // "Start over" and "Start recall" change places.
        .ignoresTapsAtFirst(isPaused)
    }

    private func choices(_ exercises: [RecallExercise]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What do you want to practice?").font(.display(25)).accessibilityAddTraits(.isHeader)
            ChoiceGrid {
                choice(exercises.count == 3 ? "A mix of all three" : "A mix of everything", "Recommended", nil)
                ForEach(exercises, id: \.self) { choice($0.title(on: topicID), $0.detail(on: topicID), $0) }
            }
        }
    }

    private func choice(_ title: String, _ detail: String, _ value: RecallExercise?) -> some View {
        let isSelected = exercise == value
        return Button { (exercise, length) = (value, nil) } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle").font(.title3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
        }
        .buttonStyle(.quiet(selected: isSelected)).accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func selected(_ lengths: [Int]) -> Int { length.flatMap { lengths.contains($0) ? $0 : nil } ?? lengths.first ?? 0 }

    private func lengths(_ lengths: [Int]) -> some View {
        let all = plan.schedule?.topicCards(topicID, exercise).count ?? 0, noun = exercise == .find ? "molecules" : "cards"
        return Flow(spacing: 8) {
            ForEach(lengths, id: \.self) { count in
                let isSelected = count == selected(lengths)
                Button(count == all ? "All \(count)" : "\(count) \(noun)") { length = count }.buttonStyle(.quiet(selected: isSelected)).accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func start(_ schedule: CardSchedule) -> some View {
        Flow {
            if isPaused {
                Button("Continue: \(session.progressText)") { navigation.openSession(topicID) }.buttonStyle(.primary)
                Button("Start over", action: begin).buttonStyle(.quiet)
            } else {
                Button(action: begin) { Label("Start recall", systemImage: "arrow.right").labelStyle(TrailingIcon()) }.buttonStyle(.primary)
            }
        }
    }

    private func begin() {
        session.start(topicID: topicID, exercise, length: selected(plan.schedule?.sessionLengths(topicID: topicID, exercise) ?? []))
        if session.isPaused { navigation.openSession(topicID) }
    }

    // MARK: The rest

    private var more: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("More on this topic").font(.display(25)).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                if let lesson = guided.lesson(on: topicID) {
                    GuidedLessonRow(shelf: guided, lesson: lesson)
                    line
                }
                ForEach(TopicLessons.on(topicID), id: \.self) { lesson in
                    LinkRow(title: lesson.title, detail: "Lesson · \(lesson.detail)", icon: "book", color: .lilac) { navigation.open(lesson) }
                    line
                }
                LinkRow(title: cardsTitle, detail: "Not a review", icon: "magnifyingglass", color: .mint) { showsCards = true }
                line
                PracticeQuestionsRow(practice: practice, catalog: catalog, topicID: topicID, hasLine: true)
                LinkRow(title: "Ask your tutor", detail: "Chat about this topic", icon: "text.bubble", color: .lilac) { navigation.askTutor(about: topicID) }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    private var line: some View { Color.line.frame(height: 1) }
    private var cardsTitle: String {
        switch topicID {
        case FunctionalGroupDeck.topicID: "Look through all \(study.groups?.groups.count ?? 0) groups"
        case AminoAcidDeck.topicID: "Look through all \(study.deck.aminoAcids.count) amino acids"
        default: "Look through the cards"
        }
    }
}

/// Opens the question chooser with the topic picked. Hidden when the topic has no questions.
struct PracticeQuestionsRow: View {
    let practice: PracticeModel
    let catalog: TopicCatalog
    let topicID: String
    var hasLine = false
    @Environment(Navigation.self) private var navigation

    private var count: Int { practice.bank.questions.count { $0.topicID == topicID && !$0.isRetired && $0.passageID == nil && !$0.isFromWorkedMistake } }

    var body: some View {
        if let open = practice.session, open.ended == nil {
            LinkRow(title: "Resume study session", detail: "You have one open on \(practice.name(of: open.topicID))", icon: "checklist", color: .sage) { navigation.openPractice() }
            if hasLine { Color.line.frame(height: 1) }
        } else if count > 0 {
            LinkRow(title: "Practice questions", detail: TopicCatalog.items(count, "question"), icon: "checklist", color: .sage) {
                practice.closeReport()
                practice.suggest(topicID)
                navigation.openPractice()
            }
            if hasLine { Color.line.frame(height: 1) }
        }
    }
}

/// Two columns of choices, or one where they would not fit.
private struct ChoiceGrid<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    @ViewBuilder let content: Content
    var body: some View {
        let isSingle = width == .compact || type.isAccessibilitySize
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: isSingle ? 1 : 2), spacing: 10) { content }
    }
}
