import DendriteCore
import SwiftUI

/// One guided lesson. In landscape the teaching is beside its question, and otherwise above it.
struct GuidedLessonPage: View {
    let model: GuidedLessonModel
    let topic: String
    let session: RecallSession
    let gaps: GapModel
    @Environment(Navigation.self) private var navigation
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var width
    @State private var room = CGSize(width: 1000, height: 1000)
    @AccessibilityFocusState private var focus: Part?

    fileprivate enum Part: Hashable { case top, hint, reply }

    /// What decides where to scroll.
    private struct Moment: Hashable {
        let position: String
        let hint: String?
        let reply: GuidedLessonModel.Reply?
        @MainActor init(_ model: GuidedLessonModel) { (position, hint, reply) = (model.position, model.hint, model.reply) }
    }

    private var isWide: Bool { room.width >= 980 && !type.isAccessibilitySize }
    /// The largest text would leave no room between the header and the buttons.
    private var isCramped: Bool { type.isAccessibilitySize && room.height < 900 }

    var body: some View {
        VStack(spacing: 0) {
            if !isCramped { header }
            ScrollViewReader { scroll in
                Page {
                    if isCramped { header.padding(.horizontal, width == .compact ? -18 : -40) }
                    Group { if model.isOver { GuidedLessonEnd(model: model, topic: topic, session: session, gaps: gaps, isWide: isWide) } else { question } }
                        .id(Part.top).accessibilityFocused($focus, equals: .top)
                    if isCramped, !model.isOver { buttons }
                }
                .onChange(of: Moment(model)) { old, new in
                    // Another step can bring its own reply, but starts at the top.
                    guard old.position == new.position else { scroll.scrollTo(Part.top, anchor: .top); focus = .top; return }
                    let part: Part = old.reply == new.reply ? .hint : .reply
                    withAnimation { scroll.scrollTo(part) }
                    focus = part
                }
            }
            if !isCramped, !model.isOver { bar }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .onDisappear { model.leave() }
        .keys(model.questionKeys + [.escape("Close") { navigation.back() }], shown: Moment(model))
        .onChange(of: model.isOver) { _, isOver in if isOver { gaps.lessonFinished(on: model.lesson.topicID) } }
    }

    private var header: some View {
        PlaceHeader(title: model.lesson.title, position: model.position, fraction: model.fraction) {
            Button("Close", systemImage: "xmark") { navigation.back() }.buttonStyle(.quiet).accessibilityHint(model.isOver ? "" : "Your place is saved.")
        }
    }

    @ViewBuilder private var question: some View {
        if let step = model.step {
            let teaching = LessonTeaching(lesson: model.lesson, step: step, isFirst: model.isFirstStep), question = LessonQuestion(model: model, focus: $focus)
            if isWide { ColumnLayout(ratio: 1.1, spacing: 22) { teaching; question } } else { VStack(spacing: 22) { teaching; question } }
        } else {
            LessonQuestion(model: model, focus: $focus).frame(maxWidth: 820).frame(maxWidth: .infinity)
        }
    }

    private var bar: some View {
        buttons
            .frame(maxWidth: 1120).padding(.horizontal, width == .compact ? 18 : 40).padding(.vertical, 12).frame(maxWidth: .infinity)
            .background(Color.paper).overlay(alignment: .top) { Color.line.frame(height: 1) }
    }

    private var buttons: some View {
        HStack(alignment: .top, spacing: 10) {
            Flow {
                if model.isSettled {
                    Button(model.nextTitle, action: model.next).buttonStyle(.primary)
                } else {
                    Button("Check", action: model.check).buttonStyle(.primary).disabled(!model.canCheck)
                        .accessibilityHint(model.canCheck ? "" : "Choose an answer first.")
                    if model.canShowHint { Button("Hint", action: model.showHint).buttonStyle(.quiet) }
                    if model.canShowAnswer { Button("Show answer", action: model.showAnswer).buttonStyle(.quiet) }
                }
            }
            if model.canGoBack { Button("Back", action: model.back).buttonStyle(.quiet).fixedSize().accessibilityHint("Shows the step before this one.") }
        }
        // Next step takes the place of Check, and Show answer that of Hint.
        .ignoresTapsAtFirst(model.position).ignoresTapsAtFirst(model.isSettled).ignoresTapsAtFirst(model.canShowHint)
    }
}

extension GuidedLessonModel {
    var questionKeys: [KeyAction] {
        if isOver { return [] }
        if isSettled { return KeyAction.go(nextTitle, next) }
        return KeyAction.answers(question.options.map(\.id), pick) + (canCheck ? KeyAction.go("Check", space: false, check) : [])
    }
}

/// What a step teaches, before its question.
private struct LessonTeaching: View {
    let lesson: GuidedLesson
    let step: GuidedLesson.Step
    let isFirst: Bool
    @State private var showsWords = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isFirst { StudyText(lesson.goal).foregroundStyle(Color.quiet) }
            StudyText(step.title).font(.display(28)).accessibilityAddTraits(.isHeader)
            ForEach(step.teach, id: \.self) { StudyText($0) }
            if !step.workedExample.isEmpty { workedExample }
            if let picture = step.picture, !picture.afterAnswer { LessonPicture(picture: picture) }
            if !lesson.conventions.isEmpty {
                Button("Words used here") { showsWords.toggle() }.buttonStyle(.quiet(selected: showsWords)).accessibilityValue(showsWords ? "Shown" : "Hidden")
                if showsWords { Reply(lesson.conventions.joined(separator: "\n\n")) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    private var workedExample: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Worked example").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            ForEach(Array(step.workedExample.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .firstTextBaseline, spacing: 8) { Text("\(index + 1).").monospacedDigit(); StudyText(line) }.accessibilityElement(children: .combine)
            }
        }
        .padding(17).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0xF2F0E8), in: .rect(cornerRadius: 16))
    }
}

/// From the asset catalog, which holds a light and a dark version. Nothing shows if it is missing.
private struct LessonPicture: View {
    let picture: GuidedLesson.Picture
    var body: some View {
        if UIImage(named: picture.name) != nil {
            Image(picture.name).resizable().scaledToFit().frame(maxWidth: 500).frame(maxWidth: .infinity)
                .accessibilityElement().accessibilityLabel(picture.alt).accessibilityAddTraits(.isImage)
        }
    }
}

private struct LessonQuestion: View {
    let model: GuidedLessonModel
    var focus: AccessibilityFocusState<GuidedLessonPage.Part?>.Binding

    var body: some View {
        let question = model.question
        VStack(alignment: .leading, spacing: 14) {
            if model.step == nil { Text(introduction).foregroundStyle(Color.quiet) }
            if let scenario = question.scenario { StudyText(scenario) }
            if let table = question.table { LessonTable(table: table) }
            StudyText(question.prompt).font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
            VStack(spacing: 9) { ForEach(question.options, content: option) }.ignoresTapsAtFirst(question.id)
            if let hint = model.hint {
                LessonNote(title: "Hint.", text: hint, color: .ink, background: Color(hex: 0xF2F0E8)).id(GuidedLessonPage.Part.hint).accessibilityFocused(focus, equals: .hint)
            }
            if let reply = model.reply {
                let isWrong = reply.kind == .wrong
                VStack(alignment: .leading, spacing: 14) {
                    LessonNote(title: reply.verdict, text: reply.text, color: isWrong ? .sideChain : .ring, background: isWrong ? Self.wrong : Color(hex: 0xEBF3E9))
                        .accessibilityFocused(focus, equals: .reply)
                    if model.isSettled, let picture = model.step?.picture, picture.afterAnswer { LessonPicture(picture: picture) }
                }
                // Keeps it clear of the buttons when it scrolls into view.
                .padding(.bottom, 12).id(GuidedLessonPage.Part.reply)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    private static let wrong = Color(hex: 0xF7EEE1)

    private var introduction: String {
        let count = model.lesson.transfer.count
        return "\(count == 2 ? "Two" : count == 3 ? "Three" : "\(count)") last questions, on your own. Your first answer counts."
    }

    private func option(_ option: SessionOption) -> some View {
        let isAnswer = model.isAnswer(option.id), wasWrong = model.wasWrong(option.id), isPicked = model.picked == option.id
        let icon = isAnswer ? "checkmark" : wasWrong ? "xmark" : isPicked ? "largecircle.fill.circle" : "circle"
        return Button { model.pick(option.id) } label: {
            Label { StudyText(option.text) } icon: { Image(systemName: icon).foregroundStyle(wasWrong ? Color.sideChain : .ink).frame(minWidth: 20) }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.quiet(selected: isPicked || isAnswer))
        .background(wasWrong ? Self.wrong : .clear, in: .rect(cornerRadius: 14))
        .overlay { if wasWrong { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.sideChain) } }
        // Not disabled, because that would fade the text.
        .allowsHitTesting(!model.isSettled && !wasWrong)
        .accessibilityLabel(option.text + (isAnswer ? ", correct" : wasWrong ? ", not right" : ""))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

private struct LessonNote: View {
    let title, text: String
    let color, background: Color
    var body: some View {
        Text("\(Text(title).bold().foregroundStyle(color)) \(Text(verbatim: text.keepingFormulasTogether))")
            .accessibilityLabel("\(title) \(text)")
            .fixedSize(horizontal: false, vertical: true)
            .padding(17).frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: .rect(cornerRadius: 16))
    }
}

/// Where there is no room for the columns, each row becomes a short list.
private struct LessonTable: View {
    let table: GuidedLesson.Table
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        Group { if type.isAccessibilitySize || width == .compact && table.columns.count > 3 { lists } else { grid } }
            .background(Color.paper).clipShape(.rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.line) }
    }

    private var grid: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow { ForEach(Array(table.columns.enumerated()), id: \.offset) { cell($1, isBold: true) } }
                .background(Color(hex: 0xF2F0E8)).accessibilityHidden(true)
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                Color.line.frame(height: 1).gridCellUnsizedAxes(.horizontal)
                GridRow { ForEach(Array(row.enumerated()), id: \.offset) { cell($1, isBold: $0 == 0).accessibilityLabel("\(table.columns[$0]): \($1)") } }
            }
        }
    }

    private func cell(_ text: String, isBold: Bool) -> some View {
        StudyText(text).font(.subheadline.weight(isBold ? .semibold : .regular)).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, table.columns.count > 3 ? 8 : 14).padding(.vertical, 11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var lists: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Color.line.frame(height: 1) }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(row.enumerated()), id: \.offset) { column, text in
                        StudyText("\(table.columns[column]): \(text)").fontWeight(column == 0 ? .semibold : .regular)
                    }
                }
                .padding(14).accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct GuidedLessonEnd: View {
    let model: GuidedLessonModel
    let topic: String
    let session: RecallSession
    let gaps: GapModel
    let isWide: Bool
    @Environment(Navigation.self) private var navigation
    @State private var showsSources = false

    var body: some View {
        Group { if isWide { ColumnLayout(ratio: 1.1, spacing: 22) { result; summary } } else { VStack(spacing: 22) { result; summary } } }
            .ignoresTapsAtFirst(true)
            .keys(keys)
    }

    private var result: some View {
        let cards = model.cards
        return VStack(alignment: .leading, spacing: 20) {
            Text("You’ve finished the lesson").font(.display(34, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
            Text("\(Text("\(model.right) of \(model.lesson.transfer.count) right on your own.").bold()) \(counting)")
            if let count = newQuestions {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 15) { about("\(TopicCatalog.items(count, "new question"))", "On your own. Dendrite grades \(count == 1 ? "it" : "them").", "list.bullet", .mint); Spacer(minLength: 0); tryThem(count).fixedSize() }
                    VStack(alignment: .leading, spacing: 14) { about("\(TopicCatalog.items(count, "new question"))", "On your own. Dendrite grades \(count == 1 ? "it" : "them").", "list.bullet", .mint); tryThem(count) }
                }
            }
            if !cards.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 15) { about(cards.count); Spacer(minLength: 0); start.fixedSize() }
                    VStack(alignment: .leading, spacing: 14) { about(cards.count); start }
                }
            }
            Flow {
                Button("Done") { navigation.back() }
                Button("Sources") { showsSources.toggle() }.accessibilityValue(showsSources ? "Shown" : "Hidden")
            }
            .buttonStyle(.quiet)
            if showsSources { SourceLinks(title: "Sources", links: model.sources.map { ($0.title, $0.url) }) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    private var counting: String {
        switch model.counted {
        case model.lesson.transfer.count: "Those count toward \(topic) in Progress. The step questions don’t."
        case 0: "They don’t count toward \(topic) in Progress this time, because you had already answered these questions or gone over them on the same day."
        case let counted: "Only \(counted) of them \(counted == 1 ? "counts" : "count") toward \(topic) in Progress, because you had already answered the rest or gone over them on the same day."
        }
    }

    /// She came here from work on her gaps, which goes on with new questions.
    private var newQuestions: Int? {
        guard let open = gaps.open, open.topicID == model.lesson.topicID, open.place.way == .lesson, open.place.step == .questions else { return nil }
        return open.run.flatMap { $0.ids.isEmpty ? nil : $0.ids.count }
    }

    private var keys: [KeyAction] {
        if let count = newQuestions { return KeyAction.go(tryTitle(count)) { navigation.startGap() } }
        return model.cards.isEmpty ? KeyAction.go("Done") { navigation.back() } : KeyAction.go("Start cards", startCards)
    }

    private func tryTitle(_ count: Int) -> String { count == 1 ? "Try it" : "Try them" }
    private func tryThem(_ count: Int) -> some View { Button(tryTitle(count)) { navigation.startGap() }.buttonStyle(.primary) }

    private func about(_ count: Int) -> some View { about("Its \(TopicCatalog.items(count, "card"))", "They join your daily review.", "rectangle.on.rectangle", .apricot) }

    private func about(_ title: String, _ detail: String, _ icon: String, _ color: Color) -> some View {
        HStack(spacing: 15) {
            IconTile(icon: icon, color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var start: some View {
        let button = Button("Start cards", action: startCards)
        if newQuestions == nil { button.buttonStyle(.primary) } else { button.buttonStyle(.quiet) }
    }

    private func startCards() {
        guard model.startCards(in: session) else { return }
        // Ending the cards leads back to where the lesson was opened.
        navigation.back()
        navigation.openSession(model.lesson.topicID)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("To remember").font(.display(25)).accessibilityAddTraits(.isHeader)
            ForEach(model.lesson.summary, id: \.self) { line in
                Label { StudyText(line) } icon: { Image(systemName: "checkmark").foregroundStyle(Color.ring) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }
}
