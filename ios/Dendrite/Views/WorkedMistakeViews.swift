import DendriteCore
import SwiftUI

/// "Fix Pip's mistake" among the ways to practice a topic. Nothing shows when there is none left.
struct WorkedMistakeRow: View {
    let shelf: WorkedMistakeShelf
    let topicID: String
    @Environment(Navigation.self) private var navigation

    var body: some View {
        if let mistake = shelf.offer(on: topicID) {
            LinkRow(title: shelf.title, detail: shelf.detail(mistake), icon: "wrench.and.screwdriver", color: .mint) { navigation.open(mistake) }
        }
    }
}

/// The made-up student's name, in Profile.
struct StudentNameSection: View {
    let study: StudyModel
    @State private var name: String

    init(study: StudyModel) {
        self.study = study
        _name = State(initialValue: study.preferences.studentName)
    }

    var body: some View {
        Section {
            TextField("Student name", text: $name).submitLabel(.done).accessibilityLabel("Student name").accessibilityIdentifier("student-name")
                .onChange(of: name) { _, text in
                    if text.count > Preferences.maximumNameLength { name = String(text.prefix(Preferences.maximumNameLength)) }
                    study.update { $0.renameStudent(name) }
                }
            Flow {
                ForEach(Preferences.suggestedStudentNames, id: \.self) { suggestion in
                    let isChosen = study.preferences.studentName == suggestion
                    Button(suggestion) { name = suggestion }.buttonStyle(.quiet(selected: isChosen)).accessibilityLabel("Name them \(suggestion)").accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
        } header: { Text("The student you help") } footer: {
            Text("A made-up student whose mistakes you put right. Their name stays on this iPad and in its backups.")
        }
    }
}

/// The worked answer, what is wrong with it, and then a question of her own.
struct WorkedMistakePage: View {
    let gaps: GapModel
    let mistakeID: String
    @Environment(Navigation.self) private var navigation
    @FocusState private var isWriting: Bool
    @AccessibilityFocusState private var isAtTop: Bool

    private var shelf: WorkedMistakeShelf { gaps.worked }
    private var notebook: NotebookModel { gaps.notebook }
    private var exercise: WorkedMistakeExercise? { shelf.exercise.flatMap { $0.mistake.id == mistakeID ? $0 : nil } }
    /// Each starts at the top.
    private var moment: String { exercise.map { $0.isOver ? "over" : $0.place.step.rawValue } ?? "" }

    var body: some View {
        ScrollViewReader { scroll in
            Page {
                PageTitle(title: shelf.title, detail: exercise.map { notebook.practice.name(of: $0.mistake.topicID) }).id("top")
                VStack(alignment: .leading, spacing: 18) {
                    if let exercise { content(exercise, scroll) } else { none }
                }
                .fixedSize(horizontal: false, vertical: true).card().frame(maxWidth: 820).frame(maxWidth: .infinity)
                .ignoresTapsAtFirst(moment)
            }
            // The first pick opens the box and the button under the steps, which may be off the screen.
            .onChange(of: exercise?.place.picked) { old, new in
                if old == nil, new != nil { withAnimation { scroll.scrollTo("worked-explanation", anchor: UnitPoint(x: 0.5, y: 0.94)) } }
            }
            .onChange(of: moment) {
                isWriting = false
                scroll.scrollTo("top", anchor: .top)
                isAtTop = true
            }
        }
        .onAppear { shelf.open(mistakeID) }
        // A note on the same idea changes with the answer, before she reads on.
        .onChange(of: exercise?.run.answer) { exercise?.answered(); notebook.refresh() }
        .task { await notebook.update() }
        .keys(keys + [.escape("Back") { navigation.back() }], shown: moment)
    }

    /// The question has keys of its own.
    private var keys: [KeyAction] {
        guard let exercise else { return KeyAction.go("Done") { navigation.back() } }
        if exercise.isOver { return KeyAction.go("Done") { navigation.back() } }
        switch exercise.place.step {
        case .find:
            return zip("12345", exercise.mistake.steps.indices).map { number, step in KeyAction(title: "Step \(number)", key: KeyEquivalent(number), canRepeat: true) { exercise.pick(step) } }
                + (exercise.place.picked == nil ? [] : KeyAction.go("See what went wrong", space: false) { exercise.compare() })
        case .compare: return KeyAction.go("Try a new question") { exercise.askQuestion() }
        case .question: return []
        }
    }

    @ViewBuilder private func content(_ exercise: WorkedMistakeExercise, _ scroll: ScrollViewProxy) -> some View {
        if exercise.isOver { end(exercise) } else {
            switch exercise.place.step {
            case .find: find(exercise, scroll)
            case .compare: compare(exercise)
            case .question:
                RunCard(run: exercise.run, title: "A new question", aside: "On your own", hide: exercise.hide) { exercise.finish() }
            }
        }
    }

    private var none: some View {
        Group {
            Text("Nothing to fix here right now").font(.display(28)).accessibilityAddTraits(.isHeader)
            Text("You’ve answered this one’s question already, or it isn’t in the app any more.")
            Button("Done") { navigation.back() }.buttonStyle(.primary)
        }
    }

    private func problem(_ exercise: WorkedMistakeExercise) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The problem").eyebrow()
            StudyText(exercise.mistake.problem).font(.title3.weight(.semibold))
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader).accessibilityFocused($isAtTop)
    }

    // MARK: Finding it

    @ViewBuilder private func find(_ exercise: WorkedMistakeExercise, _ scroll: ScrollViewProxy) -> some View {
        problem(exercise)
        VStack(alignment: .leading, spacing: 6) {
            Text("\(shelf.name)’s answer").font(.display(25)).accessibilityAddTraits(.isHeader)
            Text("One step goes wrong, and it throws off the rest. Tap the first step that goes wrong.")
        }
        VStack(spacing: 9) {
            ForEach(Array(exercise.mistake.steps.enumerated()), id: \.offset) { index, step in
                let isPicked = exercise.place.picked == index
                Button { exercise.pick(index) } label: { StepText(number: index + 1, text: step, isMarked: isPicked) }
                    .buttonStyle(.quiet(selected: isPicked)).accessibilityLabel("Step \(index + 1). \(step)").accessibilityAddTraits(isPicked ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("worked-steps")
        if let picked = exercise.place.picked {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("What goes wrong in step \(picked + 1)?").font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text("If you like, say why in your own words. Type, or tap the microphone on the keyboard. It isn’t graded or sent.").font(.subheadline).foregroundStyle(Color.quiet)
                }
                TextField("Your explanation (optional)", text: Binding(get: { exercise.place.words }, set: exercise.write), axis: .vertical)
                    .lineLimit(2...6).focused($isWriting).padding(14).background(Color.canvas, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isWriting ? Color.ring : .line) }
                    .accessibilityLabel("Your explanation, optional").accessibilityIdentifier("worked-words")
                Button("See what went wrong") { exercise.compare() }.buttonStyle(.primary)
            }
            .keptAboveKeyboard(isTyping: isWriting, hint: nil, scroll, id: "worked-explanation")
        }
    }

    // MARK: The right version

    @ViewBuilder private func compare(_ exercise: WorkedMistakeExercise) -> some View {
        let mistake = exercise.mistake, picked = exercise.place.picked ?? 0
        VStack(alignment: .leading, spacing: 8) {
            Text(Self.verdict(picked: picked, wrong: mistake.wrongStep)).font(.display(28)).foregroundStyle(exercise.isPickRight ? Color.ring : .ink).accessibilityAddTraits(.isHeader).accessibilityFocused($isAtTop)
                .accessibilityIdentifier("worked-verdict")
            if let detail = Self.detail(picked: picked, wrong: mistake.wrongStep) { Text(detail) }
        }
        VStack(alignment: .leading, spacing: 10) {
            Text("\(shelf.name) wrote").eyebrow()
            StepText(number: mistake.wrongStep + 1, text: mistake.steps[mistake.wrongStep], isMarked: false).accessibilityElement(children: .combine)
        }
        let words = exercise.place.words.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty {
            VStack(alignment: .leading, spacing: 6) { Text("You said").eyebrow(); Text(verbatim: words) }.accessibilityElement(children: .combine)
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("One way to explain it").eyebrow()
            StudyText(mistake.why)
        }
        .accessibilityElement(children: .combine)
        VStack(alignment: .leading, spacing: 12) {
            Text("The answer, put right").font(.display(25)).accessibilityAddTraits(.isHeader)
            StudyText(mistake.problem).foregroundStyle(Color.quiet)
            ForEach(Array(mistake.fixedSteps.enumerated()), id: \.offset) { index, step in StepText(number: index + 1, text: step, isMarked: false).accessibilityElement(children: .combine) }
        }
        .padding(17).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xEBF3E9), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .contain).accessibilityIdentifier("worked-fixed")
        Button("Try a new question") { exercise.askQuestion() }.buttonStyle(.primary)
    }

    static func verdict(picked: Int, wrong: Int) -> String { picked == wrong ? "Yes, step \(wrong + 1) is where it goes wrong" : "It first goes wrong in step \(wrong + 1)" }
    static func detail(picked: Int, wrong: Int) -> String? {
        picked == wrong ? nil : picked < wrong ? "Step \(picked + 1) is fine." : "You picked step \(picked + 1), which follows from the earlier slip."
    }

    // MARK: How it went

    /// The note this answer was about: the one it sorted out or left open, or else an open one on the same idea.
    private func entry(_ exercise: WorkedMistakeExercise) -> MixUpNotebook.Entry? {
        let entries = notebook.notebook.entries
        return entries.last { $0.tries.contains { $0.questionID == exercise.mistake.id } } ?? entries.last { $0.state == .open && $0.point.ideaID == exercise.mistake.ideaID }
    }

    @ViewBuilder private func end(_ exercise: WorkedMistakeExercise) -> some View {
        Text(exercise.isHidden ? "That question is hidden" : exercise.run.isRight ? "You got it right, without help" : "This one comes back on a later day")
            .font(.display(34, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader).accessibilityFocused($isAtTop).accessibilityIdentifier("worked-result")
        if exercise.isHidden { Text("It’s left out of your results. You can bring it back from Hidden questions.") } else { Text("Thanks for helping \(shelf.name).") }
        let entry = entry(exercise)
        if let entry {
            Text("Your note").eyebrow()
            StudyText(entry.sentence).font(.body.weight(.semibold))
            Text(verbatim: notebook.state(entry))
        }
        Flow {
            Button("Done") { navigation.back() }.buttonStyle(.primary)
            if let entry { Button("Open notebook") { navigation.openNotebook(entry.id) }.buttonStyle(.quiet) }
        }
    }
}

/// One numbered step of a worked answer.
private struct StepText: View {
    let number: Int
    let text: String
    let isMarked: Bool
    @ScaledMetric(relativeTo: .body) private var size = 30.0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(.body.weight(.semibold)).foregroundStyle(isMarked ? .white : Color.ink).frame(minWidth: size, minHeight: size)
                .background(isMarked ? Color.ring : .sage, in: .circle).accessibilityLabel("Step \(number)")
            StudyText(text).frame(maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
}
