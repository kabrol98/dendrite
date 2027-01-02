import DendriteCore
import SwiftUI

/// A study session from choosing a topic to the report.
struct PracticeView: View {
    let model: PracticeModel
    let topUps: TopUpModel
    var passages: PassageModel?
    var timed: TimedSectionModel?
    var week: WeekModel?
    @Environment(Navigation.self) private var navigation

    var body: some View {
        Group {
            // Each step starts at the top of the page.
            switch model.screen {
            case .choosing: PracticeChooser(model: model, topUps: topUps, passages: passages, timed: timed)
            case .question: QuestionPage(model: model).id(model.current?.questionID)
            case .outOfQuestions(let reviews): OutOfQuestions(model: model, reviews: reviews)
            case .report: ReportPage(model: model, week: week)
            }
        }
        // "Looks wrong" in the report moves the next question's button under the finger, and shows a new notice.
        .ignoresTapsAtFirst(model.screen).ignoresTapsAtFirst(model.notice)
        .onAppear { model.appeared() }
        .onDisappear { model.disappeared() }
        .onChange(of: model.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice.text).post() } }
    }
}

private struct Title: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.display(44, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader) }
}

extension PracticeModel {
    /// A session's name as a heading.
    fileprivate func title(of session: PracticeSession) -> String { session.isCheckUp ? "Short check-up" : session.coversAllTopics ? "Your review" : name(of: session.topicID) }
}

private func questions(_ count: Int) -> String { "\(count) \(count == 1 ? "question" : "questions")" }

// MARK: Choosing

private struct PracticeChooser: View {
    let model: PracticeModel
    let topUps: TopUpModel
    var passages: PassageModel?
    var timed: TimedSectionModel?
    @Environment(Navigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    @State private var topicID: String?
    @State private var length = PracticeLength.fifteen
    @State private var showsHidden = false
    @State private var text = ""
    @FocusState private var isSearching: Bool
    @State private var highlighted = 0

    var body: some View {
        // Worked out once, because a full bank has 139 topics.
        let choices = PracticeChoices(model), selected = choices.selected(topicID ?? model.suggestedTopicID)
        let found = text.allSatisfy(\.isWhitespace) ? [] : model.search(text)
        Page {
            // The keyboard leaves little room in landscape, so while typing the results come right below the search.
            if !isSearching {
                BackButton()
                Title("Study session")
                QuestionNotice(model: model)
                TopUpNote(model: topUps)
                if let passages, passages.hasPassages {
                    VStack(spacing: 0) {
                        LinkRow(title: "Science passage", detail: passages.summary, icon: "doc.text", color: .sage) { passages.closeResults(); navigation.openPassages() }
                        if let timed, timed.isOffered {
                            Color.line.frame(height: 1)
                            LinkRow(title: "Timed section", detail: "59 questions in 95 minutes, or half of that", icon: "timer", color: .sage) { timed.closeResults(); navigation.openTimed() }
                        }
                    }
                    .card()
                }
                if model.lastReported != nil || !model.bank.hidden.isEmpty {
                    Flow {
                        if model.lastReported != nil { Button("Last report", systemImage: "list.bullet.clipboard") { model.showLastReport() } }
                        if !model.bank.hidden.isEmpty { Button("Hidden questions (\(model.bank.hidden.count))", systemImage: "eye.slash") { showsHidden = true } }
                    }
                    .buttonStyle(.quiet)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                if !isSearching { heading("Pick a topic") }
                if choices.rows.isEmpty { Text("Every question is hidden. Bring one back to practice again.") } else {
                    search.searchKeys(text, $highlighted, count: found.count) { topicID = found[$0].id; isSearching = false }
                }
                if text.allSatisfy(\.isWhitespace) { all(choices, selected?.id) } else { results(found, selected?.id) }
            }
            .card()
            .accessibilityElement(children: .contain)
        }
        // Stays in reach however far down the topic is. The keyboard needs the room while typing.
        .safeAreaInset(edge: .bottom, spacing: 0) { if let selected, !isSearching { StartBar(model: model, topic: selected, length: $length) } }
        .keys([KeyAction(title: "Search topics", key: "f", modifiers: .command) { isSearching = true }])
        .sheet(isPresented: $showsHidden) { HiddenQuestions(model: model).closesWithEscape().preferredColorScheme(.light).tint(.evergreen) }
    }

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.quiet).accessibilityHidden(true)
            TextField("Search topics", text: $text).focused($isSearching).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search)
                .accessibilityIdentifier("topic-search")
            if !text.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") { text = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Color.quiet)
                    .frame(minWidth: 44, minHeight: 44).contentShape(.rect).hoverEffect()
            }
        }
        .padding(.leading, 15).padding(.trailing, text.isEmpty ? 15 : 2).frame(minHeight: 48)
        .background(Color.canvas, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.line) }
    }

    @ViewBuilder private func all(_ choices: PracticeChoices, _ selectedID: String?) -> some View {
        if !choices.due.isEmpty {
            let count = choices.due.map(\.standing.due).reduce(0, +)
            heading("Due for review", isSmall: true)
            Button("Review \(count == 1 ? "" : "all ")\(questions(count))", systemImage: "arrow.counterclockwise") { model.startReview() }.buttonStyle(.quiet)
            grid { ForEach(choices.due) { button($0, selectedID) } }
        }
        if !choices.suggested.isEmpty {
            heading("Suggested", isSmall: true)
            grid { ForEach(choices.suggested) { button($0.row, selectedID, reason: $0.reason) } }
        }
        ForEach(choices.sections) { section in
            heading(section.name, isSmall: true)
            ForEach(section.groups) { group in
                Text(group.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.quiet).padding(.top, 4).accessibilityAddTraits(.isHeader)
                grid { ForEach(group.topics) { button($0, selectedID) } }
            }
        }
    }

    @ViewBuilder private func results(_ found: [PracticeModel.TopicGroup.Row], _ selectedID: String?) -> some View {
        if found.isEmpty { Text("No topic matches. Try another word for it, or a broader one.").foregroundStyle(Color.quiet) }
        grid { ForEach(found) { row in button(row, selectedID).highlighted(found.indices.contains(highlighted) && found[highlighted].id == row.id) } }
            .followsHighlight(highlighted, found.map(\.id))
    }

    private func heading(_ text: String, isSmall: Bool = false) -> some View {
        Text(text).font(.display(isSmall ? 21 : 25)).padding(.top, isSmall ? 12 : 0).accessibilityAddTraits(.isHeader)
    }

    private func grid(@ViewBuilder _ content: () -> some View) -> some View {
        let count = width == .compact || type.isAccessibilitySize ? 1 : 2
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: count), spacing: 10, content: content)
    }

    private func button(_ row: PracticeModel.TopicGroup.Row, _ selectedID: String?, reason: String? = nil) -> some View {
        let isSelected = row.id == selectedID
        return Button { topicID = row.id; isSearching = false } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.name)
                Text(([Self.detail(row.standing)] + [reason].compactMap { $0 }).joined(separator: " · ")).font(.subheadline).foregroundStyle(Color.quiet)
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.quiet(selected: isSelected)).accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    static func detail(_ standing: QuestionBank.Standing) -> String {
        if standing == .init() { return "All done" }
        var parts = [standing.unused > 0 ? "\(standing.unused) new" : "No new questions"]
        if standing.due > 0 { parts.append("\(standing.due) to review") }
        if standing.waiting > 0 { parts.append("\(standing.waiting) back tomorrow") }
        return parts.joined(separator: " · ")
    }
}

/// The chosen topic, how long, and Start, below the list.
private struct StartBar: View {
    let model: PracticeModel
    let topic: PracticeModel.TopicGroup.Row
    @Binding var length: PracticeLength
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { name.frame(minWidth: 220, alignment: .leading); Spacer(minLength: 0); lengths; start }
            VStack(alignment: .leading, spacing: 10) { name; HStack(spacing: 10) { lengths; Spacer(minLength: 0); start } }
            VStack(alignment: .leading, spacing: 10) { name; HStack(spacing: 10) { menu; Spacer(minLength: 0); start } }
            VStack(alignment: .leading, spacing: 10) { name; menu; start }
        }
        .frame(maxWidth: 1120)
        .padding(.horizontal, width == .compact ? 18 : 40).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Color.paper)
        .overlay(alignment: .top) { Color.line.frame(height: 1) }
        // Larger than this, the bar would cover the topics in landscape.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .keys(canStart ? KeyAction.go(startTitle, space: false) { model.start(topic.id, length) } : [], shown: topic.id)
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(topic.name).font(.body.weight(.semibold)).lineLimit(2)
            Text(PracticeChooser.detail(topic.standing)).font(.subheadline).foregroundStyle(Color.quiet).lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    private var lengths: some View {
        HStack(spacing: 8) {
            ForEach(PracticeLength.allCases, id: \.self) { option in
                Button(Self.title(option)) { length = option }.buttonStyle(.quiet(selected: option == length)).fixedSize()
                    .accessibilityAddTraits(option == length ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("How long?")
    }

    private var menu: some View {
        Menu {
            Picker("How long?", selection: $length) { ForEach(PracticeLength.allCases, id: \.self) { Text(Self.title($0)).tag($0) } }
        } label: { Label(Self.title(length), systemImage: "clock") }
            .buttonStyle(.quiet).fixedSize().accessibilityLabel("How long? \(Self.title(length))")
    }

    private var startTitle: String { topic.standing.unused == 0 && topic.standing.due > 0 ? "Review \(questions(topic.standing.due))" : "Start" }
    private var canStart: Bool { topic.standing.unused + topic.standing.due > 0 }

    private var start: some View {
        Button(startTitle) { model.start(topic.id, length) }.buttonStyle(.primary).fixedSize().disabled(!canStart)
    }

    private static func title(_ length: PracticeLength) -> String { length == .freestyle ? "Until I stop" : "\(length.rawValue) min" }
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
    @Environment(\.horizontalSizeClass) private var width
    /// Where the passage is scrolled to. Each question starts at the top of its own.
    @State private var place = Place()
    /// Not observed, so scrolling doesn't draw the whole page again.
    private final class Place { var scroll = 0.0 }

    var body: some View {
        if let session = model.session, let question = model.question, let use = model.current {
            Group {
                if let passage = model.passage {
                    VStack(spacing: 0) {
                        PassageBar { top(session); QuestionNotice(model: model) }
                        PassageSplit(passage: passage, scroll: place.scroll, onScroll: { place.scroll = $0 }) { QuestionScroll(use: use) { card(question, use) } }
                    }
                } else {
                    QuestionScroll(use: use) { top(session); QuestionNotice(model: model); card(question, use) }
                }
            }
            // An answer or a hint also scrolls the page, which can bring a source link under the finger.
            .ignoresTapsAtFirst(use)
        }
    }

    private func top(_ session: PracticeSession) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { heading(session); Spacer(minLength: 16); stop }
            VStack(alignment: .leading, spacing: 12) { heading(session); stop }
        }
    }

    private func heading(_ session: PracticeSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.title(of: session)).font(.display(32, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
            TimelineView(.periodic(from: .now, by: 10)) { _ in Text(timeLeft).font(.subheadline).foregroundStyle(Color.quiet) }
        }
    }

    private var timeLeft: String {
        guard let left = model.millisecondsLeft else { return "No time limit" }
        return left == 0 ? "Time’s up. Finish this question to see your report." : "About \(max(1, (left + 59_999) / 60_000)) min left"
    }

    private var stop: some View { Button("Finish now", systemImage: "stop.circle") { model.finish() }.buttonStyle(.quiet) }

    private func card(_ question: BankQuestion, _ use: QuestionUse) -> some View {
        QuestionCard(
            model: model, content: question.content, use: use,
            eyebrow: "Question \(model.number)\(model.session?.isCheckUp == true ? " of \(model.questionCount)" : "") · \(model.isNew ? "New" : "Review")" + (model.session?.coversAllTopics == true ? " · \(model.name(of: question.topicID))" : "") + question.origin.label,
            nextTitle: model.millisecondsLeft == 0 ? "See your report" : "Next", isGenerated: question.origin == .generated, stop: .escape("Finish now") { model.finish() }) { AskButton(model: model, questionID: question.id) }
    }
}

private struct OutOfQuestions: View {
    let model: PracticeModel
    let reviews: Int

    var body: some View {
        Page {
            let topic = model.session.map { $0.coversAllTopics ? "" : " in \(model.name(of: $0.topicID))" } ?? "", isReview = model.session?.isReviewOnly == true
            Title(isReview ? "Review finished" : "No new questions left")
            QuestionNotice(model: model)
            VStack(alignment: .leading, spacing: 16) {
                Text(isReview ? "That’s every question you can review\(topic) for now." : "You’ve used every new question\(topic).")
                if reviews > 0 { Text("You can still review \(questions(reviews)) from before. Reviews are counted separately from new questions.") }
                Flow {
                    if reviews > 0 { Button("Review \(questions(reviews))") { model.acceptReview() }.buttonStyle(.primary) }
                    if reviews > 0 { finish.buttonStyle(.quiet) } else { finish.buttonStyle(.primary) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
        }
        .keys((reviews > 0 ? KeyAction.go("Review \(questions(reviews))") { model.acceptReview() } : KeyAction.go("Finish") { model.finish() }) + [.escape("Finish") { model.finish() }])
    }

    private var finish: some View { Button("Finish") { model.finish() } }
}

// MARK: Report

struct ReportPage: View {
    let model: PracticeModel
    var week: WeekModel?
    @Environment(\.dynamicTypeSize) private var type
    @Environment(Navigation.self) private var navigation

    var body: some View {
        Page {
            if let session = model.session, let report = model.report {
                VStack(alignment: .leading, spacing: 8) {
                    Text(Self.day(of: session).friendly).eyebrow()
                    Title("Your report")
                    Text(model.title(of: session)).font(.title3)
                }
                QuestionNotice(model: model)
                // After a review, what the week has next comes first.
                let next = next
                if report.items.isEmpty {
                    Text("Every question from this session is hidden or no longer in the app, so there are no results.").card()
                } else {
                    if session.isCheckUp { CheckUpSummary(model: model, report: report) } else { summary(report, next) }
                    if report.withdrawn > 0 { Text(withdrawnNote(report.withdrawn)).fixedSize(horizontal: false, vertical: true).card().accessibilityIdentifier("report-withdrawn") }
                    list("What went well", report.wentWell, empty: "Nothing was right without help this time.")
                    list("What didn’t", report.didNot, empty: "Nothing. Every answer was right without help.")
                }
                // Only one main button.
                if next != nil, !report.items.isEmpty { done.buttonStyle(.quiet) } else { done.buttonStyle(.primary) }
            }
        }
        .keys(mainKey + [.escape("Done") { model.closeReport() }])
    }

    /// Only the report of a review across topics leads on to the week.
    private var next: WeekModel.Row? { model.session?.topicID == PracticeSession.allTopics ? week?.next : nil }

    /// Return does what the main button does.
    private var mainKey: [KeyAction] {
        if let week, let next, model.report?.items.isEmpty == false {
            return KeyAction.go(next.isOpen ? next.title : "Start \(next.title)") { week.open(next.item, navigation) }
        }
        return KeyAction.go("Done") { model.closeReport() }
    }

    private var done: some View { Button("Done") { model.closeReport() } }

    /// A check-up can be finished on a later day than it was started, and then counts as taken on that one.
    static func day(of session: PracticeSession) -> LocalDay { ((session.isCheckUp ? session.ended : nil) ?? session.started).localDay }

    private func summary(_ report: SessionReport, _ next: WeekModel.Row?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("One next step").font(.display(25)).accessibilityAddTraits(.isHeader)
            if let week, let next {
                VStack(alignment: .leading, spacing: 3) {
                    Text("From your week").font(.subheadline).foregroundStyle(Color.quiet)
                    Text(verbatim: next.title).font(.body.weight(.semibold))
                    Text(verbatim: next.why).font(.subheadline)
                    Text(next.detail).font(.subheadline).foregroundStyle(Color.quiet)
                }
                .accessibilityElement(children: .combine).accessibilityIdentifier("next-step")
                Button(next.isOpen ? "Continue" : "Start") { week.open(next.item, navigation) }.buttonStyle(.primary).accessibilityLabel(next.isOpen ? next.title : "Start \(next.title)")
                if let text = Self.comingBack(report) { Text(text) }
            } else {
                Text(nextStep(report, coversAllTopics: model.session?.coversAllTopics == true)).accessibilityIdentifier("next-step")
            }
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

    private static func back(_ count: Int, _ day: LocalDay) -> String { "\(questions(count)) \(count == 1 ? "comes" : "come") back as review from \(day.friendly)." }

    /// Beside something else to do next: only what this review leaves for later.
    static func comingBack(_ report: SessionReport) -> String? {
        switch report.nextStep {
        case .revisit(_, let count, let day), .tryWithoutHints(let count, let day): back(count, day)
        case .review(let count): "You can still review \(questions(count)) from before."
        case .moreNewQuestions, .anotherTopic: nil
        }
    }

    private func nextStep(_ report: SessionReport, coversAllTopics: Bool) -> String {
        switch report.nextStep {
        case .revisit(let subtopic, let count, let day): "Go over “\(subtopic)” in your course notes. \(Self.back(count, day))"
        case .tryWithoutHints(let count, let day): "Try again without help. \(Self.back(count, day))"
        case .moreNewQuestions(let count): "Do another session on this topic. It has \(questions(count)) you haven’t used."
        case .review(let count) where coversAllTopics: "Come back to review \(questions(count)) from before."
        case .anotherTopic where coversAllTopics: "Start a session on any topic. Nothing needs review for now."
        case .review(let count): "Come back to review \(questions(count)) from before in this topic."
        case .anotherTopic: "Pick another topic. You’ve used every question here and nothing needs review for now."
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
                        Text(verbatim: (model.session?.coversAllTopics == true ? model.name(of: item.question.topicID) + " · " : "") + content.subtopic + (item.isNew ? "" : " · Review") + item.question.origin.label).font(.body.weight(.semibold))
                        StudyText(content.prompt)
                        if let passage = item.question.passageID.flatMap(model.study.passage) { Text("From the passage “\(passage.title)”").font(.subheadline).foregroundStyle(Color.quiet) }
                        StudyText(Self.answer(item)).font(.subheadline).foregroundStyle(Color.quiet)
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
    static func answer(_ item: SessionReport.Item) -> String { answer(to: item.question.content, item.optionID, item.result) }

    static func answer(to content: SessionQuestion, _ optionID: String, _ result: SessionReport.Result?) -> String {
        result == .seen ? "Your answer, after seeing it that day: \(content.options.first { $0.id == optionID }?.text ?? "")"
            : answer(to: content, optionID, wasHinted: result == .helped)
    }

    static func answer(to content: SessionQuestion, _ optionID: String, wasHinted: Bool) -> String {
        func text(_ id: String) -> String { content.options.first { $0.id == id }?.text ?? "" }
        let key = text(content.keyID)
        guard optionID == content.keyID else { return "Your answer: \(text(optionID))\nCorrect answer: \(key)" }
        return "Your answer\(wasHinted ? ", after a hint" : ""): \(key)"
    }
}
