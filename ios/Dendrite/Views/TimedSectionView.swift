import DendriteCore
import SwiftUI

/// Choosing a timed section, and its results. The section itself takes the whole screen, in `TimedSectionPage`.
struct TimedSectionView: View {
    let model: TimedSectionModel
    static let noScore = "There’s no exam score here. These questions haven’t been matched to the real exam’s scale, so a score would be a guess."

    var body: some View {
        Group {
            if model.screen == .results { TimedResults(model: model).id(model.session?.id) } else { TimedChooser(model: model) }
        }
        .ignoresTapsAtFirst(model.screen).ignoresTapsAtFirst(model.notice)
        .onAppear { model.appeared() }
        .onChange(of: model.notice) { _, notice in if let notice { AccessibilityNotification.Announcement(notice.text).post() } }
    }
}

extension TimedSectionModel {
    func title(of session: PassageSession) -> String {
        let length = SectionLength.allCases.first { $0.limitMilliseconds == session.limitMilliseconds }
        return [ExamSection(rawValue: session.section)?.title, length?.title].compactMap { $0 }.joined(separator: " · ")
    }
}

extension TimedSectionModel {
    /// Every answer can still be changed, so Return only goes on. Ending the section and hiding the clock have no keys, and neither does leaving.
    func sectionKeys(openList: @escaping @MainActor () -> Void) -> [KeyAction] {
        guard let item else { return [] }
        let isLast = neighbor(1) == nil
        var keys = KeyAction.answers(item.content.options.map(\.id)) { if self.item?.id == item.id { self.pick($0) } }
        keys += KeyAction.go(isLast ? "Check the list" : "Next", space: false) { if let next = self.neighbor(1) { self.go(to: next) } else { openList() } }
        keys += KeyAction.steps(from: neighbor(-1), to: neighbor(1)) { self.go(to: $0) }
        keys.append(KeyAction(title: isFlagged(item) ? "Remove the flag" : "Flag this question", key: "f") { self.toggleFlag() })
        keys.append(KeyAction(title: "List of questions", key: "l", run: openList))
        return keys
    }
}

extension KeyAction {
    /// Letters, because the arrow keys scroll the passage.
    fileprivate static func steps(from previous: TimedSectionModel.Item?, to next: TimedSectionModel.Item?, _ open: @escaping @MainActor (TimedSectionModel.Item) -> Void) -> [KeyAction] {
        var keys: [KeyAction] = []
        if let previous { keys.append(KeyAction(title: "Previous question", key: "p") { open(previous) }) }
        if let next { keys.append(KeyAction(title: "Next question", key: "n") { open(next) }) }
        return keys
    }
}

private func questions(_ count: Int) -> String { "\(count) \(count == 1 ? "question" : "questions")" }

// MARK: Choosing

private struct TimedChooser: View {
    @Bindable var model: TimedSectionModel
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Page {
            PageTitle(title: "Timed section", detail: "One science section at the exam’s pace: passages with their questions, and single questions in between.")
            VStack(alignment: .leading, spacing: 12) {
                heading("Pick a section")
                grid(TimedSectionModel.sections) { section in
                    button(section.title, left(section), isSelected: model.section == section) { model.choose(section) }
                }
                heading("Pick a length").padding(.top, 10)
                grid(SectionLength.allCases) { length in
                    button(length.title, "\(length.questions) questions · \(length.minutes) minutes", isSelected: model.length == length) { model.length = length }
                        .disabled(model.left(model.section, length) == 0)
                }
                if let shortage { Text(shortage).foregroundStyle(Color.sideChain).accessibilityIdentifier("timed-shortage") }
            }
            .fixedSize(horizontal: false, vertical: true)
            .card().accessibilityElement(children: .contain)
            VStack(alignment: .leading, spacing: 12) {
                heading("How it works")
                rule("The clock can’t be paused. It keeps going if you leave or close the app, so start when you have \(model.length.minutes) minutes.", "clock")
                rule("When time runs out, the section ends and every answer you picked is kept.", "hourglass.bottomhalf.filled")
                rule("There are no hints, answers or tutor until the end. You can go back, change answers and flag questions.", "flag")
                rule("Its questions are new to you, and starting uses them up. Wrong answers come back in Study session.", "arrow.counterclockwise")
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
            if !model.past.isEmpty { past }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
    }

    private func left(_ section: ExamSection) -> String {
        let (full, half) = (model.left(section, .full), model.left(section, .half))
        if full > 0 { return "\(full) full \(full == 1 ? "section" : "sections") left" }
        return half > 0 ? "\(half) half-length left" : "None left"
    }

    private var shortage: String? {
        if model.left(model.section, .full) > 0 { return nil }
        return model.left(model.section, .half) > 0
            ? "There aren’t enough unused passages and questions for a full \(model.section.title) section. You can still do a half-length one."
            : "There aren’t enough unused passages and questions for another \(model.section.title) section."
    }

    private var past: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Past sections")
            RowStack(items: model.past) { past in
                LinkRow(title: model.title(of: past.session), detail: "\(past.session.started.localDay.friendly) · \(past.score.correct) of \(past.score.total) right", icon: "list.bullet.clipboard", color: .sage) { model.open(past.session) }
            }
        }
        .card()
    }

    private var bar: some View {
        let isLeft = model.left(model.section, model.length) > 0
        let detail = Text(isLeft ? "\(model.length.questions) questions · \(model.length.minutes) minutes · No pause" : "Pick another section.").font(.subheadline).foregroundStyle(Color.quiet)
        let start = Button("Start section") { model.start() }.buttonStyle(.primary).fixedSize().disabled(!isLeft)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { detail.fixedSize(); Spacer(minLength: 0); start }
            VStack(alignment: .leading, spacing: 10) { detail; start }
        }
        .frame(maxWidth: 1120)
        .padding(.horizontal, width == .compact ? 18 : 40).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Color.paper)
        .overlay(alignment: .top) { Color.line.frame(height: 1) }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private func heading(_ text: String) -> some View { Text(text).font(.display(25)).accessibilityAddTraits(.isHeader) }
    private func rule(_ text: String, _ icon: String) -> some View { Label { Text(text) } icon: { Image(systemName: icon).foregroundStyle(Color.evergreen).frame(minWidth: 24) } }

    private func grid<Value: Hashable>(_ values: [Value], @ViewBuilder _ content: @escaping (Value) -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: width == .compact || type.isAccessibilitySize ? 1 : values.count), spacing: 10) {
            ForEach(values, id: \.self, content: content)
        }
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

// MARK: When it isn't known

/// In place of every page while it can't be read whether a section is open. Usually that passes within a second or two, and the app goes on by
/// itself. If not, this says so and lets her use the rest.
struct UnreadPage: View {
    let goOn: @MainActor () -> Void
    @State private var isLong = false

    var body: some View {
        Page {
            Text(isLong ? "Your saved answers can’t be read yet" : "Opening your saved answers").font(.display(40, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
            if isLong {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Dendrite keeps trying. Until then it doesn’t know whether you have a timed section open. Nothing was deleted.")
                    Text("You can close Dendrite and open it again, or free some storage if the iPad is almost full. Don’t delete the app: that would erase everything since your last backup.")
                    Text("You can also use the rest of Dendrite. Questions, passages and timed sections stay closed until your answers can be read. If a section is open, its answers are kept and its clock goes on. It comes back by itself.")
                }
                .fixedSize(horizontal: false, vertical: true)
                .card()
                Button("Use the rest of Dendrite", action: goOn).buttonStyle(.primary)
            } else {
                ProgressView()
            }
        }
        // Also while there are none, so that the menu drops those of the pages.
        .keys(isLong ? KeyAction.go("Use the rest of Dendrite", space: false) { goOn() } : [], shown: isLong)
        .task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            isLong = true
            AccessibilityNotification.ScreenChanged().post()
        }
    }
}

// MARK: The section

/// The open section, in place of every other screen, so that nothing else can be used until it ends.
struct TimedSectionPage: View {
    let model: TimedSectionModel
    @Environment(\.horizontalSizeClass) private var width
    @State private var showsList = false

    var body: some View {
        VStack(spacing: 0) {
            PassageBar { top }.clearOfWindowControls()
            if let item = model.item {
                if let passage = item.passage {
                    PassageSplit(passage: passage, scroll: model.scroll(in: passage), onScroll: { model.scrolled(passage, to: $0) }) { question(item) }.id(passage.id)
                } else {
                    question(item)
                }
                bottom
            } else {
                // Never a page without a way out.
                Page { Text("This section can’t go on, because its saved questions can’t be read or are no longer in the app. Your answers are kept.") }
            }
        }
        .onAppear { model.tick() }
        .onChange(of: model.item?.id) { if let item = model.item { AccessibilityNotification.Announcement("Question \(item.number) of \(model.items.count)").post() } }
        .onChange(of: model.isWarning) { _, isWarning in if isWarning { AccessibilityNotification.Announcement(TimeWarning.text(model.minutesLeft)).post() } }
        .keys(model.sectionKeys { showsList = true }, shown: model.item?.id)
        .sheet(isPresented: $showsList) { TimedList(model: model).closesWithEscape().preferredColorScheme(.light).tint(.evergreen).staysOpenAtFirst() }
    }

    /// Each question starts at its top.
    private func question(_ item: TimedSectionModel.Item) -> some View {
        Page {
            VStack(alignment: .leading, spacing: 14) {
                Text("Question \(item.number)\(item.passage == nil ? " · Single question" : "")").eyebrow()
                StudyText(item.content.prompt).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(item.content.options) { option in
                    let isPicked = model.use(item)?.optionID == option.id
                    Button { model.pick(option.id) } label: { OptionLabel(text: option.text, icon: isPicked ? "largecircle.fill.circle" : "circle") }
                        .buttonStyle(.quiet(selected: isPicked)).accessibilityLabel(option.text).accessibilityAddTraits(isPicked ? .isSelected : [])
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
        }
        .id(item.id)
    }

    @ViewBuilder private var top: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { clock; title.fixedSize(); Spacer(minLength: 0); flag; list; EndButton(model: model) }
            VStack(alignment: .leading, spacing: 8) { HStack { clock; Spacer(minLength: 0); EndButton(model: model) }; HStack { title.fixedSize(); Spacer(minLength: 0); flag; list } }
            VStack(alignment: .leading, spacing: 8) { clock; title; Flow { flag; list; EndButton(model: model) } }
        }
        TimeWarning(model: model)
    }

    private var title: some View {
        Text("\(model.session.flatMap { ExamSection(rawValue: $0.section)?.title } ?? "Section") · \(model.item?.number ?? 0) of \(model.items.count)")
            .font(.body.weight(.semibold)).monospacedDigit().accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var clock: some View {
        if model.hidesClock {
            Button("Show clock", systemImage: "clock") { model.toggleClock() }.buttonStyle(.quiet).fixedSize()
        } else {
            HStack(spacing: 2) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let left = model.remaining
                    Label(ClockText.clock(left), systemImage: "clock").font(.title3.weight(.semibold)).monospacedDigit()
                        .accessibilityElement().accessibilityLabel("\(ClockText.spoken(left)) left").accessibilityAddTraits(.updatesFrequently).accessibilityIdentifier("timed-clock")
                }
                Button("Hide clock", systemImage: "eye.slash") { model.toggleClock() }.labelStyle(.iconOnly).foregroundStyle(Color.quiet)
                    .frame(minWidth: 44, minHeight: 44).contentShape(.rect).buttonStyle(.plain).hoverEffect()
            }
            .fixedSize()
        }
    }

    private var flag: some View {
        let isFlagged = model.item.map(model.isFlagged) == true
        return Button(isFlagged ? "Flagged" : "Flag", systemImage: isFlagged ? "flag.fill" : "flag") { model.toggleFlag() }
            .buttonStyle(.quiet(selected: isFlagged)).fixedSize().disabled(model.item == nil)
            .accessibilityLabel(isFlagged ? "Remove the flag" : "Flag this question")
    }

    private var list: some View { Button("Questions", systemImage: "list.number") { showsList = true }.buttonStyle(.quiet).fixedSize().accessibilityLabel("List of questions") }

    private var bottom: some View {
        HStack {
            Button("Previous", systemImage: "chevron.left") { model.neighbor(-1).map(model.go) }.buttonStyle(.quiet).disabled(model.neighbor(-1) == nil)
            Spacer(minLength: 8)
            if let next = model.neighbor(1) { Button("Next") { model.go(to: next) }.buttonStyle(.primary) } else { Button("Check the list") { showsList = true }.buttonStyle(.primary) }
        }
        .padding(.horizontal, width == .compact ? 18 : 40).padding(.vertical, 8)
        .background(Color.paper)
        .overlay(alignment: .top) { Color.line.frame(height: 1) }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// Comes once, and keeps time until it is closed.
private struct TimeWarning: View {
    let model: TimedSectionModel
    var body: some View {
        if model.isWarning {
            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Label(Self.text(model.minutesLeft), systemImage: "clock.badge.exclamationmark").font(.body.weight(.semibold)).foregroundStyle(Color.sideChain).accessibilityIdentifier("timed-warning")
                }
                Button("OK") { model.closeWarning() }.buttonStyle(.quiet).accessibilityLabel("Close the time warning")
            }
        }
    }
    static func text(_ minutes: Int) -> String { "\(minutes) \(minutes == 1 ? "minute" : "minutes") left" }
}

private struct OptionLabel: View {
    let text, icon: String
    var body: some View {
        Label { StudyText(text) } icon: { Image(systemName: icon) }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Asks first, because a section can't be opened again.
private struct EndButton: View {
    let model: TimedSectionModel
    @State private var confirms = false
    var body: some View {
        Button("End section", systemImage: "stop.circle") { confirms = true }.buttonStyle(.quiet).fixedSize()
            .confirmationDialog("End this section?", isPresented: $confirms, titleVisibility: .visible) {
                Button("End section", role: .destructive) { model.end() }
            } message: {
                let left = model.unanswered.count
                Text("\(left == 0 ? "You answered every question." : "\(questions(left)) \(left == 1 ? "has" : "have") no answer.") You can’t go back to it after this.")
            }
    }
}

private struct TimedList: View {
    let model: TimedSectionModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Page {
                group("Flagged", model.flagged, empty: "None. Flag a question to find it here.")
                group("Unanswered", model.unanswered, empty: "You answered every question.")
                group("All questions", model.items, empty: "")
                EndButton(model: model)
            }
            // The sheet covers the warning on the page.
            .safeAreaInset(edge: .top, spacing: 0) {
                if model.isWarning { TimeWarning(model: model).padding(.horizontal, 18).padding(.vertical, 8).frame(maxWidth: .infinity).background(Color.canvas).dynamicTypeSize(...DynamicTypeSize.accessibility1) }
            }
            .background(Color.canvas).foregroundStyle(Color.ink)
            .navigationTitle("Questions").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func group(_ title: String, _ items: [TimedSectionModel.Item], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(title) (\(items.count))").font(.display(25)).accessibilityAddTraits(.isHeader)
            if items.isEmpty { Text(empty).foregroundStyle(Color.quiet) }
            Flow {
                ForEach(items) { item in
                    let (isAnswered, isFlagged) = (model.isAnswered(item), model.isFlagged(item))
                    Button { model.go(to: item); dismiss() } label: {
                        HStack(spacing: 5) {
                            Text("\(item.number)").monospacedDigit()
                            if isFlagged { Image(systemName: "flag.fill").font(.caption) }
                            if isAnswered { Image(systemName: "checkmark").font(.caption) }
                        }
                        .frame(minWidth: 30)
                    }
                    .buttonStyle(.quiet(selected: item.id == model.item?.id))
                    .accessibilityLabel("Question \(item.number), \(isAnswered ? "answered" : "no answer")\(isFlagged ? ", flagged" : "")")
                    .accessibilityAddTraits(item.id == model.item?.id ? .isSelected : [])
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card().accessibilityElement(children: .contain)
    }
}

// MARK: Results

private struct TimedResults: View {
    enum Filter: String, CaseIterable { case missed = "Missed", flagged = "Flagged", all = "All" }

    let model: TimedSectionModel
    @Environment(\.dynamicTypeSize) private var type
    @State private var filter = Filter.missed
    /// To return to its row.
    @State private var lastReviewed: String?

    private var listed: [TimedSectionModel.Item] {
        switch filter {
        case .missed: model.items.filter { !model.isRight($0) }
        case .flagged: model.flagged
        case .all: model.items
        }
    }

    var body: some View {
        if let item = model.reviewed {
            TimedReview(model: model, item: item, items: listed).onAppear { lastReviewed = item.id }.onChange(of: item.id) { lastReviewed = $1 }
        } else {
            ScrollViewReader { scroll in
                Page {
                    PageTitle(title: "Your results", detail: model.session.map { "\(model.title(of: $0)) · \($0.started.localDay.friendly)" })
                    QuestionNotice(notice: model.notice, undo: model.undoHide)
                    if model.items.isEmpty {
                        Text("Every question from this section is hidden or no longer in the app, so there are no results.").card()
                    } else {
                        summary
                        table("By kind of question", model.byKind)
                        table("By passage", model.byPassage)
                        table("By topic", model.byTopic, showsTime: false)
                        list
                    }
                    Button("Pick another section") { model.closeResults() }.buttonStyle(.primary)
                        .keys(KeyAction.go("Pick another section", space: false) { model.closeResults() })
                }
                .onAppear { if let lastReviewed { scroll.scrollTo(lastReviewed, anchor: .center) } }
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            let score = model.score, left = model.unanswered.count
            Text("\(score.correct) of \(score.total) right").font(.display(34, relativeTo: .title)).accessibilityIdentifier("timed-score")
            Text(model.ranOutOfTime ? "Time ran out, so the section ended. Every answer you picked was kept." : "You used \(ClockText.words(model.session?.activeMilliseconds ?? 0)) of \(model.limit / 60_000) min.")
            if left > 0 { Text("\(questions(left)) had no answer, and \(left == 1 ? "counts" : "count") as not right.") }
            if let back = model.comingBack { Text("\(questions(back.count)) you got wrong \(back.count == 1 ? "comes" : "come") back in Study session\(back.now == back.count ? "" : back.now == 0 ? " from \(back.from.friendly)" : ", \(back.now) of them now and the rest from \(back.from.friendly)").") }
            Text(TimedSectionView.noScore).font(.subheadline).foregroundStyle(Color.quiet)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func table(_ title: String, _ parts: [TimedSectionModel.Part], showsTime: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            heading(title)
            ForEach(parts) { part in
                if part.id != parts.first?.id { Divider() }
                let row = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
                row {
                    Text(part.name).frame(maxWidth: .infinity, alignment: .leading)
                    if showsTime { Text(ClockText.words(part.milliseconds)).foregroundStyle(Color.quiet).monospacedDigit() }
                    Text("\(part.score.correct) of \(part.score.total) right").font(.body.weight(.semibold)).monospacedDigit().frame(minWidth: type.isAccessibilitySize ? nil : 110, alignment: .trailing)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
        .card().accessibilityElement(children: .contain)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("Go over your answers")
            let reasons = MistakeReason.allCases.compactMap { reason in
                let count = model.items.count { model.reason($0) == reason }
                return count == 0 ? nil : "\(reason.title) (\(count))"
            }
            Text(reasons.isEmpty ? "Open a question to see its explanation, and to note why you missed it." : "Why you missed them: \(reasons.joined(separator: ", "))")
            Flow {
                ForEach(Filter.allCases, id: \.self) { choice in
                    Button(choice.rawValue) { filter = choice }.buttonStyle(.quiet(selected: filter == choice)).accessibilityAddTraits(filter == choice ? .isSelected : [])
                }
            }
            if listed.isEmpty { Text(filter == .missed ? "You got every question right." : "You didn’t flag any questions.").foregroundStyle(Color.quiet) }
            RowStack(items: listed) { item in
                Button { model.review(item) } label: { row(item) }.buttonStyle(.plain).hoverEffect().id(item.id)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card().accessibilityElement(children: .contain)
    }

    private func row(_ item: TimedSectionModel.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            let (isRight, isAnswered) = (model.isRight(item), model.isAnswered(item))
            Image(systemName: isRight ? "checkmark.circle.fill" : isAnswered ? "xmark.circle.fill" : "circle.dashed").foregroundStyle(isRight ? Color.ring : .sideChain)
                .accessibilityLabel(isRight ? "Right" : isAnswered ? "Wrong" : "No answer")
            VStack(alignment: .leading, spacing: 3) {
                Text("\(item.number). \(item.content.subtopic)").font(.body.weight(.semibold))
                Text([item.passage?.title ?? "Single question", ClockText.words(model.milliseconds(item)), model.isFlagged(item) ? "Flagged" : nil, model.reason(item)?.title].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Color.quiet)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading).padding(.vertical, 10).contentShape(.rect).accessibilityElement(children: .combine)
    }

    private func heading(_ text: String) -> some View { Text(text).font(.display(25)).accessibilityAddTraits(.isHeader) }
}

/// One question after the section, with its passage, the right answer and why.
private struct TimedReview: View {
    let model: TimedSectionModel
    let item: TimedSectionModel.Item
    /// The ones that Previous and Next go through.
    let items: [TimedSectionModel.Item]

    var body: some View {
        VStack(spacing: 0) {
            PassageBar {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { back; title.fixedSize(); Spacer(minLength: 0); step("Previous", "chevron.left", -1); step("Next", "chevron.right", 1) }
                    VStack(alignment: .leading, spacing: 8) { back; title; Flow { step("Previous", "chevron.left", -1); step("Next", "chevron.right", 1) } }
                }
            }
            if let passage = item.passage {
                PassageSplit(passage: passage, scroll: 0, onScroll: { _ in }) { question }.id(passage.id)
            } else {
                question
            }
        }
        .keys(keys, shown: item.id)
    }

    private var back: some View { Button("Results", systemImage: "chevron.left") { model.review(nil) }.buttonStyle(.quiet).fixedSize().accessibilityLabel("Back to your results") }
    private var title: some View { Text("Question \(item.number) of \(model.items.count)").font(.display(24)).accessibilityAddTraits(.isHeader) }

    private func step(_ title: String, _ icon: String, _ step: Int) -> some View {
        let next = neighbor(step)
        return Button(title, systemImage: icon) { model.review(next) }.buttonStyle(.quiet).fixedSize().disabled(next == nil)
    }

    private func neighbor(_ step: Int) -> TimedSectionModel.Item? {
        let index = (items.firstIndex { $0.id == item.id } ?? -2) + step
        return items.indices.contains(index) ? items[index] : nil
    }

    private var keys: [KeyAction] {
        KeyAction.steps(from: neighbor(-1), to: neighbor(1)) { model.review($0) } + [.escape("Back to your results") { model.review(nil) }]
    }

    private var question: some View {
        let content = item.content, chosen = model.use(item)?.optionID, isRight = model.isRight(item)
        return Page {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(content.subtopic) · \(ClockText.words(model.milliseconds(item)))").eyebrow()
                StudyText(content.prompt).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(content.options) { option in
                    let (isKey, isChosen) = (option.id == content.keyID, option.id == chosen)
                    OptionLabel(text: option.text, icon: isKey ? "checkmark.circle.fill" : isChosen ? "xmark.circle.fill" : "circle")
                        .font(.body.weight(.medium)).padding(.horizontal, 15).padding(.vertical, 12)
                        .background(isChosen ? Color.chosen : Color.paper.opacity(0.6), in: .rect(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isChosen ? Color.ring : Color.line) }
                        .accessibilityElement().accessibilityLabel(option.text + (isChosen ? ", your answer" : "") + (isKey ? ", correct" : ""))
                }
                Reply((isRight ? "Right." : chosen == nil ? "You didn’t answer this one." : model.comesBack(item) ? "Not quite. This one comes back in Study session." : "Not quite. You’ve got it right since.") + " " + content.explanation)
                SourceLinks(title: StudySession.label, links: content.sources.map { ($0.title, $0.url) })
                if !isRight {
                    Text("Why did you miss it?").font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Flow {
                        ForEach(MistakeReason.allCases, id: \.self) { reason in
                            let isSelected = model.reason(item) == reason
                            Button(reason.title) { model.setReason(reason, item) }.buttonStyle(.quiet(selected: isSelected)).accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
                Divider()
                Button("Looks wrong", systemImage: "flag") { model.hide(item) }.buttonStyle(.quiet).accessibilityHint("Hides this question and leaves it out of your results. You can bring it back.")
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
        }
        .id(item.id)
    }
}
