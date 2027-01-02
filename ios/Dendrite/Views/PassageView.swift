import DendriteCore
import SwiftUI

/// One science passage, from choosing it to the results.
struct PassageView: View {
    let model: PassageModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch model.screen {
            case .choosing: PassageChooser(model: model)
            case .question: PassagePage(model: model)
            case .results: PassageResults(model: model)
            }
        }
        // "Looks wrong" moves the next question's button under the finger, and shows a new notice.
        .ignoresTapsAtFirst(model.screen).ignoresTapsAtFirst(model.notice)
        .onAppear { model.appeared() }
        .onDisappear { model.savePlace() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { model.savePlace() } }
        .onChange(of: model.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice.text).post() } }
    }
}

private func passages(_ count: Int) -> String { "\(count) new \(count == 1 ? "passage" : "passages")" }
private func newQuestions(_ count: Int) -> String { "\(count) new \(count == 1 ? "question" : "questions")" }
/// What an update took away, under the results of a passage or a timed section.
func withdrawnNote(_ count: Int) -> String { "\(count) \(count == 1 ? "question is" : "questions are") no longer in the app, so \(count == 1 ? "it’s" : "they’re") left out here. Your answers are kept." }

private struct PassageChooser: View {
    @Bindable var model: PassageModel
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type

    private static let sections = [ExamSection.bioBiochem, .chemPhys, .psychSoc]

    var body: some View {
        Page {
            PageTitle(title: "Science passage", detail: "Read a short study, then answer its questions. The studies and their numbers are invented for practice.")
            QuestionNotice(model: model)
            VStack(alignment: .leading, spacing: 12) {
                heading("Pick a section")
                grid {
                    button("Any section", left(.init()), isSelected: model.filter.section == nil) { model.filter = .init() }
                    ForEach(Self.sections, id: \.self) { section in
                        button(section.title, left(.init(section: section.rawValue)), isSelected: model.filter.section == section.rawValue) {
                            model.filter = .init(section: section.rawValue)
                        }
                    }
                }
                if let section = model.filter.section {
                    heading("Pick a topic").padding(.top, 10)
                    grid {
                        button("Any topic", "A passage from this section", isSelected: model.filter.topicID == nil) { model.filter.topicID = nil }
                        ForEach(model.topics(in: section)) { topic in
                            button(topic.name, topic.unused > 0 ? passages(topic.unused) : topic.added > 0 ? newQuestions(topic.added) : "All used", isSelected: model.filter.topicID == topic.id) { model.filter.topicID = topic.id }
                        }
                    }
                    Text("A passage can also ask about other topics.").font(.subheadline).foregroundStyle(Color.quiet)
                }
            }
            .card()
            .accessibilityElement(children: .contain)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
    }

    private func left(_ filter: PassageModel.Filter) -> String {
        let (unused, added) = (model.unusedCount(filter), model.addedCount(filter))
        return unused == 0 && added > 0 ? newQuestions(added) : passages(unused)
    }

    private static func startTitle(_ offer: PassageModel.Offer?) -> String { offer?.isRepeat == true ? "Repeat a passage" : offer?.added.isEmpty == false ? "Start new questions" : "Start passage" }

    private var bar: some View {
        let offer = model.offer(model.filter)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { detail(offer).fixedSize(); Spacer(minLength: 0); start(offer) }
            VStack(alignment: .leading, spacing: 10) { detail(offer); start(offer) }
        }
        .frame(maxWidth: 1120)
        .padding(.horizontal, width == .compact ? 18 : 40).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Color.paper)
        .overlay(alignment: .top) { Color.line.frame(height: 1) }
        // Larger than this, the bar would cover the topics in landscape.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .keys(offer == nil ? [] : KeyAction.go(Self.startTitle(offer), space: false) { model.start() }, shown: [model.filter.section, model.filter.topicID])
    }

    private func detail(_ offer: PassageModel.Offer?) -> some View {
        Text(offer.map { $0.isRepeat ? "You’ve used all of these. This repeats the one from longest ago." : !$0.added.isEmpty ? "A passage you’ve used, with \(newQuestions($0.added.count)) from an update." : "\(visibleCount($0.passage)) questions · No time limit" } ?? "Every question here is hidden.")
            .font(.subheadline).foregroundStyle(Color.quiet)
    }

    private func visibleCount(_ passage: Passage) -> Int { passage.questions.count { model.record.flags[$0.id] == nil } }

    private func start(_ offer: PassageModel.Offer?) -> some View {
        Button(Self.startTitle(offer)) { model.start() }.buttonStyle(.primary).fixedSize().disabled(offer == nil)
    }

    private func heading(_ text: String) -> some View { Text(text).font(.display(25)).accessibilityAddTraits(.isHeader) }

    private func grid(@ViewBuilder _ content: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: width == .compact || type.isAccessibilitySize ? 1 : 2), spacing: 10, content: content)
    }

    private func button(_ title: String, _ detail: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.quiet(selected: isSelected)).accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct PassagePage: View {
    let model: PassageModel

    var body: some View {
        if let passage = model.passage, let question = model.question, let use = model.current {
            VStack(spacing: 0) {
                PassageBar {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { BackButton(); title.fixedSize(); Spacer(minLength: 0); stop }
                        VStack(alignment: .leading, spacing: 8) { HStack { BackButton(); Spacer(minLength: 0); stop }; title }
                        VStack(alignment: .leading, spacing: 8) { BackButton(); stop; title }
                    }
                    QuestionNotice(model: model)
                }
                PassageSplit(passage: passage, scroll: model.scroll, onScroll: model.scrolled) {
                    // Each question starts at its top, while the passage stays where it was.
                    QuestionScroll(use: use) {
                        QuestionCard(
                            model: model, content: question.content, use: use, eyebrow: "Question \(model.number) of \(model.questions.count)",
                            nextTitle: model.isLast ? "See your results" : "Next question") {}
                    }
                    .id(question.id)
                    // An answer or a hint also scrolls the page, which can bring a source link under the finger.
                    .ignoresTapsAtFirst(use)
                }
            }
        } else {
            // Never a page without a way out.
            Page {
                BackButton()
                Text("This passage can’t go on, because its saved questions can’t be read or are no longer in the app. Your answers are kept.")
                Button("Finish now") { model.finish() }.buttonStyle(.primary)
            }
        }
    }

    private var title: some View { Text("Science passage").font(.display(24)).accessibilityAddTraits(.isHeader) }
    private var stop: some View { Button("Finish now", systemImage: "stop.circle") { model.finish() }.buttonStyle(.quiet).fixedSize() }
}

private struct PassageResults: View {
    let model: PassageModel
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Page {
            PageTitle(title: "Your results", detail: model.passage?.title)
            QuestionNotice(model: model)
            VStack(alignment: .leading, spacing: 12) {
                let score = model.score, seen = model.uncounted, left = model.questions.count - model.answered.count
                if score.total > 0 { Text("\(score.correct) of \(score.total) right without help").font(.display(25)).accessibilityIdentifier("passage-score") }
                else if seen > 0 { Text("No score this time").font(.display(25)).accessibilityIdentifier("passage-no-score") }
                if seen > 0 {
                    Text("\(seen) \(seen == 1 ? "answer doesn’t" : "answers don’t") count, because you’d already seen the right \(seen == 1 ? "one" : "ones") the same day.").accessibilityIdentifier("passage-seen")
                }
                if let back = model.comingBack {
                    Text("\(back.count) \(back.count == 1 ? "question comes" : "questions come") back in Study session from \(back.from.friendly), with the passage.")
                } else if !model.answered.isEmpty { Text("Nothing from this passage needs review.") }
                if !model.withdrawn.isEmpty { Text(withdrawnNote(model.withdrawn.count)).accessibilityIdentifier("passage-withdrawn") }
                if left > 0 { Text("You left \(left) \(left == 1 ? "question" : "questions") unanswered.") }
                if model.answered.isEmpty, left == 0 { Text("Every question here is hidden or no longer in the app, so there are no results.") }
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
            if !model.answered.isEmpty { list }
            Button("Pick another passage") { model.closeResults() }.buttonStyle(.primary)
                .keys(KeyAction.go("Pick another passage", space: false) { model.closeResults() })
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your answers").font(.display(25)).accessibilityAddTraits(.isHeader)
            ForEach(model.answered, id: \.question.id) { question, use in
                if question.id != model.answered.first?.question.id { Divider() }
                let result = model.result(use), isRight = result == .right, content = question.content
                let row = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 20))
                row {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(content.subtopic).font(.body.weight(.semibold))
                            StudyText(content.prompt)
                            StudyText(ReportPage.answer(to: content, use.optionID ?? "", result)).font(.subheadline).foregroundStyle(Color.quiet)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: isRight ? "checkmark.circle.fill" : use.optionID == content.keyID ? "lightbulb" : "xmark.circle.fill")
                            .foregroundStyle(isRight ? Color.ring : .sideChain)
                            .accessibilityLabel(result == .seen ? "Right, but doesn’t count" : result == .helped ? "Right with a hint" : use.optionID == content.keyID ? "Right" : "Wrong")
                    }
                    .accessibilityElement(children: .combine)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Looks wrong", systemImage: "flag") { model.hide(question.id) }.buttonStyle(.quiet).fixedSize()
                        .accessibilityLabel("Looks wrong: \(content.prompt)")
                }
            }
        }
        .card()
        .accessibilityElement(children: .contain)
    }
}
