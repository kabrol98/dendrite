import DendriteCore
import SwiftUI

struct TodayView: View {
    let study: StudyModel
    let tutor: TutorModel
    let operons: TutorModel
    let drawing: DrawingModel
    let exams: ExamPlanModel
    let sessions: PracticeModel
    let facts: FactModel
    let examLog: ExamLogPrompt
    @Environment(Navigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let step = step
        Page {
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(minLength: 16); logButton }
                VStack(alignment: .leading, spacing: 14) { title; logButton }
            }
            if study.asksForExamDay { ExamDayPrompt(study: study) }
            hero(step)
            Columns { practice } trailing: { milestone }
            NextExamCard(plan: exams)
            ViewThatFits(in: .horizontal) {
                HStack { countdown; Spacer(); customize }
                VStack(alignment: .leading) { countdown; customize }
            }
        }
        // Confirming the MCAT date moves the suggestion's button under the finger.
        .ignoresTapsAtFirst(study.asksForExamDay)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(study.now().instant, format: .dateTime.weekday(.wide).month(.wide).day()).eyebrow()
            Text(greeting).font(.display(44, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
        }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: study.now().instant) {
        case 4..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }

    private var logButton: some View {
        Button("I just studied…", systemImage: "plus") { navigation.sheet = .log }.buttonStyle(.quiet)
    }

    private var stacksArt: Bool { width == .compact || type.isAccessibilitySize }

    /// Works through every question and card, so read it once per screen update.
    private var step: TodayStep { .next(lessons: [tutor, operons], sessions: sessions, facts: facts, examLog: examLog) }

    private func hero(_ step: TodayStep) -> some View {
        let heroText = heroText(step)
        return Group {
            if stacksArt {
                heroText.padding(22)
            } else {
                // Text keeps clear of the art, which fills the rest of the card.
                ColumnLayout(ratio: 1.42, spacing: 0) {
                    heroText.padding(34)
                    HeroArt().clipped()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sage)
        .clipShape(.rect(cornerRadius: 24))
    }

    private func heroText(_ step: TodayStep) -> some View {
        let text = words(for: step)
        return VStack(alignment: .leading, spacing: 12) {
            Text(text.eyebrow).eyebrow()
            Text(verbatim: text.title).font(.display(38, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
            Text(verbatim: text.detail).font(.body).fixedSize(horizontal: false, vertical: true)
            Flow {
                Button { follow(step) } label: { Label(text.button, systemImage: "arrow.right").labelStyle(TrailingIcon()) }.buttonStyle(.primary)
                if case .logExam(let exam) = step {
                    Button("No thanks") { examLog.dismiss(exam) }.buttonStyle(.quiet).accessibilityHint("Stops asking about this exam. You can still log questions from Practice exams.")
                }
            }
            .padding(.top, 6)
            // "No thanks" puts the next suggestion's button under the finger.
            .ignoresTapsAtFirst(step)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain).accessibilityIdentifier("today-suggestion")
    }

    private func words(for step: TodayStep) -> (eyebrow: String, title: String, detail: String, button: String) {
        switch step {
        case .resumeSession(let topicID):
            let isReview = topicID == PracticeSession.allTopics
            let due = isReview ? 0 : sessions.dueCount
            return ("Study session", isReview ? "Finish your review" : "Finish your session", "You have a session open on \(sessions.name(of: topicID))."
                    + (due == 0 ? "" : " You also have \(due) \(due == 1 ? "question" : "questions") due for review."), "Resume session")
        case .logExam(let exam):
            let when = exam.day == exams.today ? "When you’re done, it" : "It"
            return ("Practice exam", "Log what you missed on \(exam.name)?", "\(when) takes a few taps for each question: the topic, and why you missed it.", "Log missed questions")
        case .reviewDue(let count):
            return ("Due today", "\(count) \(count == 1 ? "question is" : "questions are") back", "Try \(count == 1 ? "it" : "them") again. A right answer without a hint settles a question.",
                    count == 1 ? "Review 1 question" : "Review all \(count) questions")
        case .lesson(.geneExpression, let hasStarted):
            return ("Bio / Biochem  ·  5 min", "What controls gene expression?", introduction, "\(hasStarted ? "Resume" : "Start") lesson with \(study.preferences.tutorName)")
        case .lesson(let lesson, let hasStarted):
            return ("Bio / Biochem", lesson.title, hasStarted ? "You’ve started this lesson but not finished it." : "\(lesson.steps.count) questions on how bacteria switch genes on and off.", "\(hasStarted ? "Resume" : "Start") lesson")
        case .factCards(let due):
            return ("Due today", "\(due) fact \(due == 1 ? "card is" : "cards are") back", facts.summary + ".", "Practice fact cards")
        case .practice(let topicID):
            return ("After your lesson", "Practice \(sessions.name(of: topicID).lowercasedFirst)", "You’ve finished the lesson. Now try some questions on it.", "Practice this topic")
        case .chooseTopic: return ("Study session", "Practice a topic", "Pick a topic and a time.", "Choose a topic")
        case .recall: return ("Recall", "Practice amino acids", "Name each one from its structure.", "Start recall")
        }
    }

    private func follow(_ step: TodayStep) {
        switch step {
        case .resumeSession: navigation.openPractice()
        case .logExam(let exam): navigation.sheet = .examLog(exam.id)
        case .reviewDue:
            sessions.startReview()
            navigation.openPractice()
        case .lesson(let lesson, _): navigation.open(lesson)
        case .factCards: navigation.practiceFacts()
        case .practice(let topicID):
            sessions.suggest(topicID)
            navigation.openPractice()
        case .chooseTopic: chooseTopic()
        case .recall: navigation.practice(.structure)
        }
    }

    /// Never an old report, even if one was left open.
    private func chooseTopic() {
        sessions.closeReport()
        navigation.openPractice()
    }

    /// Mentions earlier study only when it was logged.
    private var introduction: String {
        guard let prior = tutor.priorLessons else {
            return "Explore how cells control the amount of protein they make, even when they have the same DNA."
        }
        return "\(prior.when) you studied \(prior.titles.formatted(.list(type: .and))). Now explore how two cells with the same DNA make different proteins."
    }

    /// Everything the suggestion above leaves out. Not private, so a test can measure it.
    var practice: some View {
        let step = step, due = sessions.dueCount
        return VStack(alignment: .leading, spacing: 6) {
            Text("Quick practice").font(.display(25)).accessibilityAddTraits(.isHeader)
            if case .resumeSession = step {
                // No other session can start until the open one is finished, so only the exam's log is offered.
                if let exam = examLog.exam {
                    row("Log what you missed", exam.name, "square.and.pencil", .apricot) { navigation.sheet = .examLog(exam.id) }
                    line
                }
            } else {
                if due > 0, step != .reviewDue(due) {
                    row("Review questions", "\(due) due · Works offline", "arrow.counterclockwise", .apricot) { follow(.reviewDue(due)) }
                    line
                }
                if sessions.hasQuestions, step != .chooseTopic {
                    row("Study session", "Pick a topic and a time · Works offline", "checklist", .sage, action: chooseTopic)
                    line
                }
            }
            if step != .recall {
                let ready = study.readyCount(.structure)
                row("Amino acid recall", ready == 0 ? "Nothing due · Works offline" : "\(ready) ready · Works offline", "flask", .apricot) { navigation.practice(.structure) }
                line
            }
            if case .factCards = step {} else if facts.hasCards {
                row("Fact cards", [facts.summary + " · Works offline", facts.todayReason].compactMap { $0 }.joined(separator: "\n"), "rectangle.stack", .chosen) { navigation.practiceFacts() }
                line
            } else if facts.isUnreadable {
                Text(FactModel.unreadableNote).font(.subheadline).padding(.vertical, 10)
                line
            }
            // Finished lessons stay in Tutor.
            ForEach([tutor, operons].filter { !$0.isAtEnd && !isSuggested($0.lesson, step) }, id: \.lesson) { model in
                let (solved, total) = (model.solvedCount, model.lesson.steps.count)
                row(model.lesson.title, (solved == 0 ? "\(total) questions" : "\(solved) of \(total) done") + " · Works offline", "switch.2", .mint) { navigation.open(model.lesson) }
                line
            }
            row("Draw a side chain", "\(drawing.status) · Apple Pencil or touch", "scribble.variable", .lilac) { navigation.practice(.drawing) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    private var line: some View { Color.line.frame(height: 1) }

    private func isSuggested(_ lesson: Lesson, _ step: TodayStep) -> Bool { if case .lesson(lesson, _) = step { true } else { false } }

    private func row(_ title: String, _ detail: String, _ icon: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 15) {
                Image(systemName: icon).font(.title3).frame(width: 48, height: 48).background(color, in: .rect(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.semibold))
                    Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            .multilineTextAlignment(.leading).padding(.vertical, 10).contentShape(.rect)
        }
        .buttonStyle(.plain).hoverEffect()
    }

    private var milestone: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Milestone").font(.display(25)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("View progress", systemImage: "arrow.right") { navigation.destination = .progress }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).contentShape(.rect).buttonStyle(.plain).hoverEffect()
            }
            StructureMilestone(study: study)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    private var countdown: some View {
        Button { navigation.sheet = .profile } label: { Label(examText, systemImage: "calendar").frame(minHeight: 44) }.buttonStyle(.plain).font(.callout.weight(.medium))
    }
    private var examText: String {
        switch study.daysToExam {
        case .some(1): "1 day to MCAT"
        case .some(0): "MCAT is today"
        case .some(let days) where days > 0: "\(days) days to MCAT"
        default: "Set your MCAT date"
        }
    }
    private var customize: some View {
        Button("Customize tutor") { navigation.sheet = .profile }.buttonStyle(.plain).font(.callout.weight(.medium)).frame(minHeight: 44)
    }
}

/// Asks once whether the preset MCAT date is right. Card reviews and practice exams are planned around it.
private struct ExamDayPrompt: View {
    let study: StudyModel
    @State private var date: Date

    init(study: StudyModel) {
        self.study = study
        _date = State(initialValue: study.preferences.examDate)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("When is your MCAT?").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("Your reviews and practice exams are planned around this day. You can change it later in Profile.").foregroundStyle(Color.quiet)
            Flow {
                DatePicker("MCAT date", selection: $date, displayedComponents: .date).labelsHidden()
                Button("Confirm date") { study.setExamDay(LocalDay(containing: date, in: .current)) }.buttonStyle(.primary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
        // Changed in Profile while this shows.
        .onChange(of: study.preferences.examDay) { date = study.preferences.examDate }
        .accessibilityElement(children: .contain).accessibilityIdentifier("exam-day-prompt")
    }
}

struct StructureMilestone: View {
    let study: StudyModel
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { ring; text.frame(minWidth: 130, alignment: .leading) }
            VStack(alignment: .leading, spacing: 14) { ring; text }
        }
    }
    private var ring: some View { MilestoneRing(milestone: study.milestone(.structure)) }
    private var text: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Amino acid structures").font(.body.weight(.semibold))
            Text("Type each name from its structure.").font(.subheadline).foregroundStyle(Color.quiet)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 10) { configuration.title; configuration.icon } }
}

private extension String {
    /// "Gene regulation" inside a heading.
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
