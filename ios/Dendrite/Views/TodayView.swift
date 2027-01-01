import DendriteCore
import SwiftUI

struct TodayView: View {
    let study: StudyModel
    let guided: GuidedLessonShelf
    let lessons: [TutorModel]
    let exams: ExamPlanModel
    let sessions: PracticeModel
    let plan: RecallPlan
    let review: RecallSession
    let session: RecallSession
    let catalog: TopicCatalog
    let examLog: ExamLogPrompt
    let week: WeekModel
    let gaps: GapModel
    let openWork: OpenWorkModel
    var passages: PassageModel?
    var scorePrompt: ExamScorePrompt?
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
            WhatsNewCard()
            if study.asksForExamDay { ExamDayPrompt(study: study) }
            hero(step)
            if let scorePrompt, let exam = scorePrompt.exam { ScoreOffer(prompt: scorePrompt, plan: exams, exam: exam) }
            // One tap away whatever is suggested above it.
            if step != .review { DailyReviewCard(plan: plan, review: review) }
            WeekCard(week: week, gaps: gaps)
            Columns(ratio: 1) { oneTopic } trailing: { jumpBackIn(step) }
            NextExamCard(plan: exams)
            milestone
            ViewThatFits(in: .horizontal) {
                HStack { countdown; Spacer(); customize }
                VStack(alignment: .leading) { countdown; customize }
            }
        }
        .onAppear { review.refresh(); session.refresh(); scorePrompt?.refresh() }
        .task { await scorePrompt?.watch() }
        // Nothing starts by key while the date waits for an answer, since Return there would seem to confirm it.
        .keys(study.asksForExamDay ? [] : KeyAction.go(words(for: step).button, space: false) { follow(step) }, shown: words(for: step).title)
        // Confirming the MCAT date moves the suggestion's button under the finger.
        .ignoresTapsAtFirst(study.asksForExamDay)
        // So does closing the offer to add scores, for what is below it.
        .ignoresTapsAtFirst(scorePrompt?.exam?.id)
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
    private var step: TodayStep { .next(lessons: lessons, sessions: sessions, plan: plan, examLog: examLog, open: openWork.recent) }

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
        case .timedSection: return ("Timed section", "Finish your timed section", "It’s still open, and its clock is running.", "Back to your section")
        case .resumeSession(let topicID):
            let isReview = topicID == PracticeSession.allTopics
            let due = isReview ? 0 : sessions.dueCount
            return ("Study session", isReview ? "Finish your review" : "Finish your session", "You have a session open on \(sessions.name(of: topicID))."
                    + (due == 0 ? "" : " You also have \(due) \(due == 1 ? "question" : "questions") due for review."), "Continue session")
        case .open(let work): return words(for: work)
        case .logExam(let exam):
            let when = exam.day == exams.today ? "When you’re done, it" : "It"
            return ("Practice exam", "Log what you missed on \(exam.name)?", "\(when) takes a few taps for each question: the topic, and why you missed it.", "Log missed questions")
        case .reviewDue(let count):
            return ("Due today", "\(count) \(count == 1 ? "question is" : "questions are") back", "Try \(count == 1 ? "it" : "them") again. A right answer without a hint settles a question.",
                    count == 1 ? "Review 1 question" : "Review all \(count) questions")
        case .lesson(.geneExpression, let hasStarted):
            return ("Bio / Biochem  ·  5 min", "What controls gene expression?", introduction, "\(hasStarted ? "Continue" : "Start") lesson with \(study.preferences.tutorName)")
        case .lesson(let lesson, let hasStarted):
            return ("Bio / Biochem", lesson.title, hasStarted ? "You’ve started this lesson but not finished it." : "\(lesson.steps.count) questions on how bacteria switch genes on and off.", "\(hasStarted ? "Continue" : "Start") lesson")
        case .review:
            let today = plan.today(isStarted: review.hasAnswers)
            return ("Due today", today.title, [today.line, today.note].compactMap { $0 }.joined(separator: "\n"), today.start ?? "Open review")
        case .practice(let topicID):
            return ("After your lesson", "Practice \(sessions.name(of: topicID).lowercasedFirst)", "You’ve finished the lesson. Now try some questions on it.", "Practice this topic")
        case .chooseTopic: return ("Study session", "Practice a topic", "Pick a topic and a time.", "Choose a topic")
        case .recall: return ("Recall", "Pick a topic to recall", "Flashcards, structures and drawing for every topic.", "Pick a topic")
        }
    }

    private func words(for work: OpenWork) -> (eyebrow: String, title: String, detail: String, button: String) {
        switch work {
        case .recall(let id): ("Recall", "Finish recalling \(plan.name(of: id).lowercasedFirst)", session.progressText + ".", "Continue recall")
        case .passage: ("Science passage", "Finish your passage", passages?.openPassage.map { "“\($0.title)” is still open. Your answers so far are saved." } ?? "", "Continue passage")
        case .guidedLesson(let id): ("Lesson", guided.model(id)?.lesson.title ?? "Finish your lesson", guided.model(id).map { "\($0.position)." } ?? "", "Continue lesson")
        case .gap(let id): ("Your gaps", "Finish working on \(plan.name(of: id).lowercasedFirst)", gaps.open.map { "\($0.position)." } ?? "", "Continue")
        // These have steps of their own.
        case .session, .review, .lesson: words(for: TodayStep.continuing(work))
        }
    }

    private func follow(_ work: OpenWork) {
        switch work {
        case .recall(let id): navigation.openSession(id)
        case .passage: navigation.openPassages()
        case .guidedLesson(let id): guided.model(id).map { navigation.open($0.lesson) }
        case .gap(let id):
            gaps.clearNotice()
            gaps.open.map { navigation.continueGap($0, lesson: guided.lesson(on: id)) }
        case .session, .review, .lesson: follow(TodayStep.continuing(work))
        }
    }

    private func follow(_ step: TodayStep) {
        switch step {
        case .open(let work): follow(work)
        case .timedSection: navigation.openTimed()
        case .resumeSession: navigation.openPractice()
        case .logExam(let exam): navigation.openLog(exam, in: exams.mistakes)
        case .reviewDue:
            sessions.startReview()
            navigation.openPractice()
        case .lesson(let lesson, _): navigation.open(lesson)
        case .review: navigation.openReview()
        case .practice(let topicID):
            sessions.suggest(topicID)
            navigation.openPractice()
        case .chooseTopic: chooseTopic()
        case .recall: navigation.destination = .recall
        }
    }

    /// Never an old report, even if one was left open.
    private func chooseTopic() {
        sessions.closeReport()
        navigation.openPractice()
    }

    /// Mentions earlier study only when it was logged.
    private var introduction: String {
        guard let prior = lessons.first?.priorLessons else {
            return "Explore how cells control the amount of protein they make, even when they have the same DNA."
        }
        return "\(prior.when) you studied \(prior.titles.formatted(.list(type: .and))). Now explore how two cells with the same DNA make different proteins."
    }

    /// Not private, so a test can measure it.
    var oneTopic: some View {
        let step = step
        return VStack(alignment: .leading, spacing: 6) {
            Text("Work on one topic").font(.display(25)).accessibilityAddTraits(.isHeader)
            RowStack(items: rows(step)) { row in LinkRow(title: row.title, detail: row.detail, icon: row.icon, color: row.color, action: row.action) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    private struct Row: Identifiable {
        let title, detail, icon: String
        let color: Color
        let action: () -> Void
        var id: String { title }
    }

    /// What is waiting first, then the three ways to work on a topic.
    private func rows(_ step: TodayStep) -> [Row] {
        var rows: [Row] = []
        let due = sessions.dueCount
        // No other session can start until the open one is finished.
        let isOpen = step == .timedSection || sessions.session.map { $0.ended == nil } == true
        // Unfinished work goes ahead of it.
        if let exam = examLog.exam, step != .logExam(exam) { rows.append(Row(title: "Log what you missed", detail: exam.name, icon: "square.and.pencil", color: .apricot) { navigation.openLog(exam, in: exams.mistakes) }) }
        if !isOpen, due > 0, step != .reviewDue(due) {
            rows.append(Row(title: "Review questions", detail: "\(due) due · Works offline", icon: "arrow.counterclockwise", color: .apricot) { follow(.reviewDue(due)) })
        }
        rows.append(Row(title: "Recall a topic", detail: "Flashcards, structures and drawing", icon: "rectangle.on.rectangle", color: .apricot) { navigation.destination = .recall })
        if !isOpen, sessions.hasQuestions { rows.append(Row(title: "Study session", detail: passages?.hasPassages == true ? "Practice questions and passages" : "Practice questions", icon: "checklist", color: .sage, action: chooseTopic)) }
        rows.append(Row(title: "Ask your tutor", detail: "About any topic", icon: "text.bubble", color: .lilac) { navigation.destination = .tutor })
        return rows
    }

    /// What else is unfinished, an open study session before the latest of the rest, then topics.
    private func jumpBackIn(_ step: TodayStep) -> some View {
        let open = openWork.waiting(besides: step).compactMap(row)
        let recalled = session.isPaused ? session.round.topicID : nil
        let topics = catalog.suggested(3 - open.count, except: recalled).map { topic in
            Row(title: topic.name, detail: catalog.detail(topic.id), icon: topic.subject.icon, color: topic.subject.color) { navigation.openTopic(topic.id) }
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Jump back in").font(.display(25)).accessibilityAddTraits(.isHeader)
            RowStack(items: open + topics) { row in LinkRow(title: row.title, detail: row.detail, icon: row.icon, color: row.color, action: row.action) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    private func row(_ work: OpenWork) -> Row? {
        switch work {
        case .session(let id): Row(title: "Continue your session", detail: sessions.name(of: id).capitalizedFirst, icon: "checklist", color: .sage) { follow(work) }
        case .recall(let id): catalog.topic(id).map { topic in Row(title: "Continue \(topic.name)", detail: session.progressText, icon: topic.subject.icon, color: topic.subject.color) { follow(work) } }
        case .passage: passages?.openPassage.map { passage in Row(title: "Continue your passage", detail: passage.title, icon: "doc.text", color: .sage) { follow(work) } }
        case .guidedLesson(let id): guided.model(id).map { model in Row(title: model.lesson.title, detail: guided.detail(model.lesson), icon: "book", color: .lilac) { follow(work) } }
        case .lesson(let lesson): Row(title: lesson.title, detail: "Lesson not finished", icon: "book", color: .lilac) { follow(work) }
        case .review, .gap: nil
        }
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
