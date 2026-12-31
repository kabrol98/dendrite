import DendriteCore
import SwiftUI

/// A study session from choosing a topic to the report.
struct PracticeView: View {
    let model: PracticeModel
    let topUps: TopUpModel
    @Environment(Navigation.self) private var navigation

    var body: some View {
        Group {
            // Each step starts at the top of the page.
            switch model.screen {
            case .choosing: PracticeChooser(model: model, topUps: topUps)
            case .question: QuestionPage(model: model).id(model.current?.questionID)
            case .outOfQuestions(let reviews): OutOfQuestions(model: model, reviews: reviews)
            case .report: ReportPage(model: model)
            }
        }
        .onAppear { model.appeared() }
        .onDisappear { model.disappeared() }
        .onChange(of: model.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice.text).post() } }
    }
}

private struct Notice: View {
    let model: PracticeModel

    var body: some View {
        if let notice = model.notice {
            Flow {
                Label(notice.text, systemImage: "info.circle").foregroundStyle(Color.sideChain).frame(minHeight: 44).accessibilityIdentifier("practice-notice")
                if notice.hidden != nil {
                    Button("Undo", systemImage: "arrow.uturn.backward") { model.undoHide() }.buttonStyle(.quiet).accessibilityLabel("Undo hiding the question")
                }
            }
        }
    }
}

private struct Title: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.display(44, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader) }
}

private func questions(_ count: Int) -> String { "\(count) \(count == 1 ? "question" : "questions")" }

// MARK: Choosing

private struct PracticeChooser: View {
    let model: PracticeModel
    let topUps: TopUpModel
    @Environment(Navigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    @State private var topicID: String?
    @State private var length = PracticeLength.fifteen
    @State private var showsHidden = false

    var body: some View {
        // Worked out once, because a full bank has 139 topics.
        let groups = model.groups, rows = groups.flatMap(\.topics)
        // The student's choice, or the first topic with something to do.
        let selected = rows.first { $0.id == topicID ?? model.suggestedTopicID } ?? rows.first { $0.standing.unused + $0.standing.due > 0 } ?? rows.first
        Page {
            Button("Today", systemImage: "chevron.left") { navigation.destination = .today }.buttonStyle(.quiet).accessibilityLabel("Back to Today")
            Title("Study session")
            Notice(model: model)
            TopUpNote(model: topUps)
            if width == .compact || type.isAccessibilitySize {
                // One column. Below the topics, Start would be more than a hundred rows down.
                time(selected)
                topics(groups, selected?.id)
            } else {
                Columns(ratio: 1.2) { topics(groups, selected?.id) } trailing: { time(selected) }
            }
            Flow {
                if model.lastReported != nil { Button("Last report", systemImage: "list.bullet.clipboard") { model.showLastReport() } }
                if !model.bank.hidden.isEmpty { Button("Hidden questions (\(model.bank.hidden.count))", systemImage: "eye.slash") { showsHidden = true } }
            }
            .buttonStyle(.quiet)
        }
        .sheet(isPresented: $showsHidden) { HiddenQuestions(model: model).preferredColorScheme(.light).tint(.evergreen) }
    }

    private func topics(_ groups: [PracticeModel.TopicGroup], _ selectedID: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pick a topic").font(.display(25)).accessibilityAddTraits(.isHeader)
            if groups.isEmpty { Text("Every question is hidden. Bring one back to practice again.") }
            ForEach(groups) { group in
                Text(group.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.quiet).padding(.top, 6).accessibilityAddTraits(.isHeader)
                ForEach(group.topics) { row in
                    let isSelected = row.id == selectedID
                    Button { topicID = row.id } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.name)
                            Text(Self.detail(row.standing)).font(.subheadline).foregroundStyle(Color.quiet)
                        }
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.quiet(selected: isSelected)).accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        .accessibilityElement(children: .contain)
    }

    private static func detail(_ standing: QuestionBank.Standing) -> String {
        if standing == .init() { return "All done" }
        var parts = [standing.unused > 0 ? "\(standing.unused) new" : "No new questions"]
        if standing.due > 0 { parts.append("\(standing.due) to review") }
        if standing.waiting > 0 { parts.append("\(standing.waiting) back tomorrow") }
        return parts.joined(separator: " · ")
    }

    private func time(_ selected: PracticeModel.TopicGroup.Row?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How long?").font(.display(25)).accessibilityAddTraits(.isHeader)
            ForEach(PracticeLength.allCases, id: \.self) { option in
                let isSelected = option == length
                Button { length = option } label: {
                    Text(option == .freestyle ? "Until I stop" : "\(option.rawValue) minutes").frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.quiet(selected: isSelected)).accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Text("Time pauses when you leave, and you can always finish the question you’re on.").font(.footnote).foregroundStyle(Color.quiet)
            if let selected {
                let standing = selected.standing
                if standing.unused > 0 {
                    // The selected topic can be far down the list.
                    Text(selected.name).font(.body.weight(.semibold)).padding(.top, 4)
                } else {
                    Text(standing.due > 0
                        ? "You’ve used every new question in \(selected.name). You can review \(questions(standing.due)) you missed."
                        : "You’ve used every new question in \(selected.name)." + (standing.waiting > 0 ? " \(questions(standing.waiting)) you missed can be reviewed tomorrow." : " Nothing needs review."))
                        .padding(.top, 4)
                }
                Button(standing.unused == 0 && standing.due > 0 ? "Review \(questions(standing.due))" : "Start") { model.start(selected.id, length) }
                    .buttonStyle(.primary).disabled(standing.unused + standing.due == 0).padding(.top, 4)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
        .accessibilityElement(children: .contain)
    }
}

private struct HiddenQuestions: View {
    let model: PracticeModel

    var body: some View {
        HiddenList(title: "Hidden questions", sections: [.init(
            rows: model.bank.hidden.map { .init(id: $0.id, text: $0.content.prompt, detail: model.name(of: $0.topicID)) },
            footer: model.bank.hidden.isEmpty ? "Nothing is hidden." : "You said these look wrong. Bringing one back also brings back any answer you gave.",
            bringBack: { model.bringBack($0) })])
    }
}

// MARK: Answering

/// Opens the tutor on one answered question. Shows nothing until it has been answered.
private struct AskButton: View {
    let model: PracticeModel
    let questionID: String
    @Environment(Navigation.self) private var navigation

    var body: some View {
        if let answered = model.answered(questionID) {
            Button("Ask \(model.tutorName)", systemImage: "text.bubble") { navigation.sheet = .question(answered) }.buttonStyle(.quiet)
        }
    }
}

private struct QuestionPage: View {
    let model: PracticeModel
    @AccessibilityFocusState private var readsFeedback: Bool
    private static let feedbackID = "feedback"

    var body: some View {
        if let session = model.session, let question = model.question, let use = model.current {
            ScrollViewReader { scroll in
                Page {
                    ViewThatFits(in: .horizontal) {
                        HStack { heading(session); Spacer(minLength: 16); stop }
                        VStack(alignment: .leading, spacing: 12) { heading(session); stop }
                    }
                    Notice(model: model)
                    card(question, use)
                }
                // Feedback can open below the edge of the screen.
                .onChange(of: use) { withAnimation { scroll.scrollTo(Self.feedbackID, anchor: .bottom) } }
            }
        }
    }

    private func heading(_ session: PracticeSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.name(of: session.topicID)).font(.display(32, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
            TimelineView(.periodic(from: .now, by: 10)) { _ in Text(timeLeft).font(.subheadline).foregroundStyle(Color.quiet) }
        }
    }

    private var timeLeft: String {
        guard let left = model.millisecondsLeft else { return "No time limit" }
        return left == 0 ? "Time’s up. Finish this question to see your report." : "About \(max(1, (left + 59_999) / 60_000)) min left"
    }

    private var stop: some View { Button("Finish now", systemImage: "stop.circle") { model.finish() }.buttonStyle(.quiet) }

    private func card(_ question: BankQuestion, _ use: QuestionUse) -> some View {
        let content = question.content
        return VStack(alignment: .leading, spacing: 14) {
            Text("Question \(model.number) · \(model.isNew ? "New" : "Review")" + question.origin.label).eyebrow()
            Text(verbatim: content.prompt).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            ForEach(content.options) { option in
                Button { model.answer(option.id); readsFeedback = true } label: {
                    Label { Text(verbatim: option.text) } icon: { Image(systemName: icon(option, content, use)) }
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.quiet(selected: use.optionID == option.id))
                // Not disabled once answered, because that would fade the text being read.
                .allowsHitTesting(use.optionID == nil)
                .accessibilityLabel(label(option, content, use))
            }
            VStack(alignment: .leading, spacing: 14) {
                if use.optionID != nil {
                    Reply(feedback(content, use) + " " + content.explanation).accessibilityFocused($readsFeedback)
                    SourceLinks(title: StudySession.label, links: content.sources.map { ($0.title, $0.url) })
                } else if use.wasHinted {
                    Reply(content.hint)
                }
                Flow {
                    if use.optionID != nil {
                        Button(model.millisecondsLeft == 0 ? "See your report" : "Next") { model.next() }.buttonStyle(.primary).keyboardShortcut(.return, modifiers: [])
                    } else if !use.wasHinted {
                        Button("Hint", systemImage: "lightbulb") { model.showHint() }.buttonStyle(.quiet)
                    }
                    AskButton(model: model, questionID: content.id)
                    Button("Looks wrong", systemImage: "flag") { model.hide(content.id) }.buttonStyle(.quiet)
                        .accessibilityHint("Hides this question and leaves it out of your results. You can bring it back.")
                }
            }
            .id(Self.feedbackID)
            if question.origin == .generated, use.optionID != nil { GeneratedNote() }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    private func icon(_ option: SessionOption, _ content: SessionQuestion, _ use: QuestionUse) -> String {
        guard let chosen = use.optionID else { return "circle" }
        if option.id == content.keyID { return "checkmark.circle.fill" }
        return option.id == chosen ? "xmark.circle.fill" : "circle"
    }

    private func label(_ option: SessionOption, _ content: SessionQuestion, _ use: QuestionUse) -> String {
        guard let chosen = use.optionID else { return option.text }
        return option.text + (option.id == chosen ? ", your answer" : "") + (option.id == content.keyID ? ", correct" : "")
    }

    private func feedback(_ content: SessionQuestion, _ use: QuestionUse) -> String {
        guard use.optionID == content.keyID else { return "Not quite. This one comes back on a later day." }
        return use.wasHinted ? "Right, with a hint. This one comes back on a later day." : "Right."
    }
}

private struct OutOfQuestions: View {
    let model: PracticeModel
    let reviews: Int

    var body: some View {
        Page {
            let topic = model.session.map { model.name(of: $0.topicID) } ?? "", isReview = model.session?.isReviewOnly == true
            Title(isReview ? "Review finished" : "No new questions left")
            Notice(model: model)
            VStack(alignment: .leading, spacing: 16) {
                Text(isReview ? "That’s every question you can review in \(topic) for now." : "You’ve used every new question in \(topic).")
                if reviews > 0 { Text("You can still review \(questions(reviews)) you missed before. Reviews are counted separately from new questions.") }
                Flow {
                    if reviews > 0 { Button("Review \(questions(reviews))") { model.acceptReview() }.buttonStyle(.primary) }
                    if reviews > 0 { finish.buttonStyle(.quiet) } else { finish.buttonStyle(.primary) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
        }
    }

    private var finish: some View { Button("Finish") { model.finish() } }
}

// MARK: Report

struct ReportPage: View {
    let model: PracticeModel
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Page {
            if let session = model.session, let report = model.report {
                VStack(alignment: .leading, spacing: 8) {
                    Text(session.started.localDay.friendly).eyebrow()
                    Title("Your report")
                    Text(model.name(of: session.topicID)).font(.title3)
                }
                Notice(model: model)
                if report.items.isEmpty {
                    Text("Every question from this session is hidden, so there are no results.").card()
                } else {
                    summary(report)
                    list("What went well", report.wentWell, empty: "Nothing was right without help this time.")
                    list("What didn’t", report.didNot, empty: "Nothing. Every answer was right without help.")
                }
                Button("Done") { model.closeReport() }.buttonStyle(.primary)
            }
        }
    }

    private func summary(_ report: SessionReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("One next step").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text(nextStep(report)).accessibilityIdentifier("next-step")
            Divider().padding(.vertical, 2)
            if report.new.total > 0 { fact("New questions right without help", report.new) }
            if report.review.total > 0 { fact("Review questions right without help", report.review) }
            if let last = report.onlyHinted.last {
                let count = report.onlyHinted.count
                Text("You opened the hint on \(questions(count)) without answering. \(count == 1 ? "It comes" : "They come") back as review from \(last.used.localDay.adding(days: 1).friendly).")
                    .accessibilityIdentifier("only-hinted")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
        .accessibilityElement(children: .contain)
    }

    private func fact(_ title: String, _ tally: Tally) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer()
            Text("\(tally.correct) of \(tally.total)").font(.body.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func nextStep(_ report: SessionReport) -> String {
        func back(_ count: Int, _ day: LocalDay) -> String {
            "\(questions(count)) \(count == 1 ? "comes" : "come") back as review from \(day.friendly)."
        }
        return switch report.nextStep {
        case .revisit(let subtopic, let count, let day): "Go over “\(subtopic)” in your course notes. \(back(count, day))"
        case .tryWithoutHints(let count, let day): "Try again without the hint. \(back(count, day))"
        case .moreNewQuestions(let count): "Do another session on this topic. It has \(questions(count)) you haven’t used."
        case .review(let count): "Come back to review \(questions(count)) you missed before in this topic."
        case .anotherTopic: "Pick another topic. You’ve used every question here and nothing needs review."
        }
    }

    private func list(_ title: String, _ items: [SessionReport.Item], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.display(25)).accessibilityAddTraits(.isHeader)
            if items.isEmpty { Text(empty) }
            ForEach(items) { item in
                if item.id != items.first?.id { Divider() }
                let content = item.question.content
                // Buttons beside very large text would leave it a few letters wide.
                let stacks = type.isAccessibilitySize
                let row = stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 20))
                row {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: content.subtopic + (item.isNew ? "" : " · Review") + item.question.origin.label).font(.body.weight(.semibold))
                        Text(verbatim: content.prompt)
                        Text(verbatim: Self.answer(item)).font(.subheadline).foregroundStyle(Color.quiet)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: stacks ? .leading : .trailing, spacing: 10) {
                        AskButton(model: model, questionID: item.id).accessibilityLabel("Ask \(model.tutorName): \(content.prompt)")
                        Button("Looks wrong", systemImage: "flag") { model.hide(item.id) }.buttonStyle(.quiet)
                            .accessibilityLabel("Looks wrong: \(content.prompt)")
                    }
                    .fixedSize()
                }
            }
        }
        .card()
        .accessibilityElement(children: .contain)
    }

    /// Labels, because an option can be a whole sentence with its own capital and full stop.
    static func answer(_ item: SessionReport.Item) -> String {
        func text(_ id: String) -> String { item.question.content.options.first { $0.id == id }?.text ?? "" }
        let key = text(item.question.content.keyID)
        return switch item.result {
        case .right: "Your answer: \(key)"
        case .helped: "Your answer, after a hint: \(key)"
        case .wrong: "Your answer: \(text(item.optionID))\nCorrect answer: \(key)"
        }
    }
}
